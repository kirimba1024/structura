import Assets
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest
import simd

final class EndCrystalModelTests: XCTestCase {
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case minecraft
            case clientSha1 = "client_sha1"
            case captures
        }

        struct Capture: Decodable {
            private enum CodingKeys: String, CodingKey {
                case age
                case showBottom = "show_bottom"
                case vertices
            }

            let age: Int
            let showBottom: Bool
            let vertices: [[Float]]
        }
        let minecraft: String
        let clientSha1: String
        let captures: [Capture]
    }

    func testStaticAssemblyMatchesCapturedNativePositionsAndUVs() throws {
        let path = try TestResources.repositoryURL("docs/research/2026-10-28-render-surfaces/evidence/native-crystal.json")
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: path))
        let library = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(library.parts["END_CRYSTAL"])
        XCTAssertEqual(native.minecraft, "1.21.1")
        XCTAssertEqual(native.clientSha1, "30c73b1c5da787909b2f73340419fdf13b9def88")
        let captures = native.captures
        XCTAssertEqual(captures.count, 4)
        for capture in captures {
            let data: NBT = .compound(["ShowBottom": .byte(capture.showBottom ? 1 : 0)])
            let actual = try XCTUnwrap(EndCrystalModel.geometry(root, data: data, age: Float(capture.age))).flatMap { $0 }
            XCTAssertEqual(actual.count, capture.showBottom ? 96 : 72)
            for (a, b) in zip(actual, capture.vertices) {
                for axis in 0..<5 { XCTAssertEqual(a[axis], b[axis], accuracy: 0.00001) }
            }
        }
    }

    func testOnlyAByteShowBottomChangesTheBaseAndTypedNBTIsKept() throws {
        let materials = try TestResources.java1211Materials()
        for tag: NBT? in [nil, .byte(0), .byte(1), .byte(-1), .int(0), .long(0), .string("false"), .compound(["Foreign": .short(7)])] {
            let saved = try entity(showBottom: tag)
            let original = saved.data
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            XCTAssertEqual(mesh.faces.count, tag == .byte(0) ? 18 : 24)
            XCTAssertTrue(mesh.limitations.isEmpty)
            XCTAssertTrue(mesh.faces.allSatisfy { !$0.singleSided && $0.lowAlphaCutoff && $0.color.w == 1 })
            XCTAssertEqual(saved.data, original)
            XCTAssertEqual(saved.data["Foreign"], .long(9_007_199_254_740_993))
            XCTAssertEqual(saved.data["ShowBottom"], tag)
        }
    }

    func testAllShellsAreSeparatePlanesAndSavedRotationDoesNotInventAnAnimationPhase() throws {
        let materials = try TestResources.java1211Materials()
        let baseline = try SurfaceMesh.build(entity: entity(), materials: materials)
        for angles: (Float, Float) in [(0, 0), (90, 45), (-170, -90)] {
            let mesh = try SurfaceMesh.build(entity: entity(yaw: angles.0, pitch: angles.1), materials: materials)
            XCTAssertEqual(mesh.faces.map { Array($0.points) }, baseline.faces.map { Array($0.points) })
            for (index, face) in mesh.faces.enumerated() {
                let normal = simd_normalize(simd_cross(face.points[1] - face.points[0], face.points[2] - face.points[0]))
                for other in mesh.faces.dropFirst(index + 1) {
                    XCTAssertFalse(other.points.allSatisfy { abs(simd_dot(normal, $0 - face.points[0])) < 0.00001 })
                }
            }
        }
    }

    func testWorldCardPreviewAndPickingUseTheSameAssemblyAndMaterial() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        for showBottom in [false, true] {
            let saved = try entity(showBottom: .byte(showBottom ? 1 : 0))
            let origin = SIMD3<Float>(8, 64, 8)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 80, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: library, materials: materials).attach(to: empty, column: column)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials))
            XCTAssertEqual(packet.objects.count, mesh.faces.count)
            XCTAssertTrue(packet.objects.allSatisfy { !$0.singleSided && $0.lowAlphaCutoff && $0.valid })
            XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) })
            XCTAssertEqual(preview.shape?.faces, shape.faces)
            XCTAssertEqual(shape.intersection(origin: SIMD3<Double>(origin) + SIMD3(0, -0.75, -4), direction: SIMD3(0, 0, 1)) != nil, showBottom)
            for (index, face) in mesh.faces.enumerated() {
                let object = packet.objects[index]
                for corner in 0..<4 {
                    XCTAssertEqual(SIMD3(object.points[corner].x, object.points[corner].y, object.points[corner].z) - origin, face.points[corner])
                }
                XCTAssertEqual(face.uv[0], object.geometry.uv0)
                for (vertex, corner) in [0, 1, 2, 0, 2, 3].enumerated() {
                    let actual = preview.geometry.vertices[index * 6 + vertex]
                    XCTAssertEqual(SIMD3(actual.position.x, actual.position.y, actual.position.z), face.points[corner])
                    XCTAssertEqual(actual.position.w, Float(RenderSurfaceTwoSided | RenderSurfaceLowAlphaCutoff))
                }
            }
            let card = try SelectionModel.build(mesh, materials: materials)
            XCTAssertEqual(card.opaque.count, mesh.faces.count * 6)
            XCTAssertTrue(card.translucent.isEmpty)
            XCTAssertTrue(card.opaque.allSatisfy { $0.position.w == Float(RenderSurfaceTwoSided | RenderSurfaceLowAlphaCutoff) })
        }
    }

    func testCPUThumbnailKeepsTheNativeHalfAlphaTexelsAndFaceOrder() throws {
        let materials = try TestResources.java1211Materials()
        let mesh = try SurfaceMesh.build(entity: entity(showBottom: .byte(0)), materials: materials)
        let original = try OrthographicRaster.thumbnail(mesh, materials: materials, side: 128)
        let reversed = try OrthographicRaster.thumbnail(SurfaceMesh(faces: Array(mesh.faces.reversed()), limitations: []), materials: materials, side: 128)
        XCTAssertTrue(original.pixels == reversed.pixels)
        XCTAssertGreaterThan(original.pixels.filter { $0 != 0 }.count, 100)
        let atlas = try XCTUnwrap(materials.objects?.atlas)
        let tile = try XCTUnwrap(atlas.tiles["entity/end_crystal/end_crystal"])
        let uv = (tile.origin + SIMD2<Float>(96.5, 56.5)) / SIMD2(Float(atlas.width), Float(atlas.height))
        let sample = (Int(tile.origin.x) + 96 + (Int(tile.origin.y) + 56) * atlas.width) * 4
        XCTAssertEqual(atlas.pixels[sample + 3], 127)
        var face = SurfaceFace(
            points: [.init(-0.5, 0, 0), .init(0.5, 0, 0), .init(0.5, 1, 0), .init(-0.5, 1, 0)],
            uv: Array(repeating: uv, count: 4), texture: -1, color: .init(repeating: 1))
        face.lowAlphaCutoff = true
        let visible = try OrthographicRaster.thumbnail(SurfaceMesh(faces: [face], limitations: []), materials: materials, side: 128)
        face.lowAlphaCutoff = false
        let missing = try OrthographicRaster.thumbnail(SurfaceMesh(faces: [face], limitations: []), materials: materials, side: 128)
        XCTAssertGreaterThan(visible.pixels.filter { $0 != 0 }.count, 100)
        XCTAssertTrue(missing.pixels.allSatisfy { $0 == 0 })
    }

    private func entity(showBottom: NBT? = nil, yaw: Float = 0, pitch: Float = 0) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:end_crystal"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(8), .double(64), .double(8)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Age": .int(37), "Foreign": .long(9_007_199_254_740_993),
        ]
        fields["ShowBottom"] = showBottom
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
