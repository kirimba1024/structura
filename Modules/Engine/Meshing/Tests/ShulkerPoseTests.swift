import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class ShulkerPoseTests: XCTestCase {
    private struct NativePart: Decodable {
        let transform: [Float]
        let children: [String: NativePart]
        let visible: Bool
    }

    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha256 = "client_sha256"
            case poses
            case headPoses
            case headYaws
            case placements
        }

        let version: String
        let clientSha256: String
        let poses: [String: NativePart]
        let headPoses: [String: NativePart]
        let headYaws: [String: NativePart]
        let placements: [String: [Float]]
    }

    func testEverySettledPeekAndSavedHeadPitchMatchesTheNativeModel() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let root = try XCTUnwrap(models.parts["SHULKER"])
        let native = try reference()
        XCTAssertEqual(native.poses.count, 101)
        XCTAssertEqual(native.headPoses.count, 3)
        XCTAssertEqual(native.headYaws.count, 3)
        for peek in 0...100 {
            let saved = try entity(peek: .byte(Int8(peek)))
            let expected = applying(try XCTUnwrap(native.poses[String(peek)]), to: root)
            for name in ["base", "head", "lid"] {
                let reference = try XCTUnwrap(ArticulatedModel.anchor(expected, name: name, data: .compound([:])))
                let actual = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: saved.data))
                assertEqual(actual, reference, "Peek \(peek), \(name)")
            }
            XCTAssertTrue(EntityModelParts.requiresPose(saved.data))
        }
        for pitch in [-35, 0, 80] {
            let saved = try entity(peek: .byte(65), yaw: 137, pitch: Float(pitch))
            let expected = applying(try XCTUnwrap(native.headPoses[String(pitch)]), to: root)
            assertEqual(
                try XCTUnwrap(ArticulatedModel.anchor(root, name: "head", data: saved.data)),
                try XCTUnwrap(ArticulatedModel.anchor(expected, name: "head", data: .compound([:]))), "Pitch \(pitch)")
        }
    }

    func testAllSixAttachmentsAtThreeSavedYawsMatchTheNativeRenderer() throws {
        let materials = try TestResources.java1211Materials()
        let root = try XCTUnwrap(materials.objects?.parts["SHULKER"])
        let native = try reference()
        XCTAssertEqual(native.placements.count, 18)
        for face in 0..<6 {
            for yaw in [0, 90, 237] {
                let placement = try matrix(XCTUnwrap(native.placements["\(face)-\(yaw)"]))
                for peek in [0, 33, 100] {
                    let saved = try entity(peek: .byte(Int8(peek)), face: .byte(Int8(face)), yaw: Float(yaw))
                    let posed = applying(try XCTUnwrap(native.poses[String(peek)]), to: root)
                    var children = posed.children
                    children["head"] = applying(try XCTUnwrap(native.headYaws[String(yaw)]?.children["head"]), to: try XCTUnwrap(root.children["head"]))
                    let expectedRoot = ModelPart(transform: posed.transform, cubes: posed.cubes, children: children, visible: posed.visible)
                    let expected = ArticulatedModel.faces(expectedRoot, data: .compound([:]))
                    let actual = try packet(saved, materials: materials)
                    XCTAssertEqual(actual.objects.count, 18)
                    XCTAssertEqual(actual.objects.count, expected.count)
                    XCTAssertTrue(actual.issues.isEmpty)
                    for (source, quad) in zip(expected, actual.objects) {
                        for (vertex, actual) in zip(source, quad.points) {
                            let p = placement * SIMD4(vertex[0], vertex[1], vertex[2], 1)
                            let target = SIMD3(p.x + 0.5, p.y, p.z + 0.5)
                            for axis in 0..<3 { XCTAssertEqual(actual[axis], target[axis], accuracy: 0.00002, "Face \(face), yaw \(yaw), Peek \(peek)") }
                        }
                    }
                }
            }
        }
    }

    func testUnknownValuesAndForeignNamespacesKeepDataAndTheFallbackPose() throws {
        let materials = try TestResources.java1211Materials()
        let root = try XCTUnwrap(materials.objects?.parts["SHULKER"])
        let unposed = ArticulatedModel.faces(root, data: .compound([:]))
        for value: NBT in [.byte(-1), .byte(101), .int(1000), .long(.max), .float(50), .double(0.5), .string("50"), .compound([:])] {
            let saved = try entity(peek: value)
            XCTAssertFalse(ShulkerPose.active(saved.data))
            XCTAssertFalse(EntityModelParts.requiresPose(saved.data))
            XCTAssertEqual(ArticulatedModel.faces(root, data: saved.data), unposed)
            XCTAssertEqual(saved.data["Peek"], value)
        }
        let baseline = try packet(entity(peek: .byte(50)), materials: materials)
        for value: NBT in [.byte(-1), .byte(6), .int(1000), .long(.max), .float(2), .string("north"), .compound([:])] {
            let saved = try entity(peek: .byte(50), face: value)
            XCTAssertNil(ShulkerPose.attachment(saved.data, baseline: 24.016))
            let actual = try packet(saved, materials: materials)
            XCTAssertEqual(actual.objects.map(\.points), baseline.objects.map(\.points))
            XCTAssertEqual(actual.objects.map(\.material), baseline.objects.map(\.material))
            XCTAssertEqual(saved.data["AttachFace"], value)
        }
        let foreign = try entity(peek: .byte(100), face: .byte(2), id: "example:shulker")
        XCTAssertFalse(ShulkerPose.active(foreign.data))
        XCTAssertNil(ShulkerPose.attachment(foreign.data, baseline: 24.016))
        XCTAssertEqual(ArticulatedModel.faces(root, data: foreign.data), unposed)
        XCTAssertEqual(foreign.data["id"], .string("example:shulker"))
    }

    func testWorldPreviewExportAndPickingShareTheExtendedGeometryWithoutChangingNBT() throws {
        let materials = try TestResources.java1211Materials()
        for face in 0..<6 {
            let saved = try entity(peek: .byte(100), face: .byte(Int8(face)))
            let original = saved.data
            let world = try packet(saved, materials: materials)
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials))
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials)
            let points = world.objects.map { $0.points.map { SIMD3($0.x, $0.y, $0.z) } }
            XCTAssertEqual(points, mesh.faces.map { Array($0.points) })
            XCTAssertEqual(points, shape.faces)
            XCTAssertEqual(points, preview.shape?.faces)
            XCTAssertTrue(world.motions.isEmpty)
            let animated = try packet(saved, materials: materials, animate: true)
            XCTAssertFalse(animated.motions.isEmpty)
            XCTAssertTrue(animated.objects.contains { $0.motionIndex > 0 })
            XCTAssertEqual(animated.objects.map(\.points), world.objects.map(\.points))
            XCTAssertTrue(mesh.limitations.isEmpty)
            let centers = shape.faces.map { $0.reduce(SIMD3<Float>.zero, +) / 4 }
            let extended = try XCTUnwrap(
                centers.indices.max { simd_length(centers[$0] - SIMD3(0.5, 0.5, 0.5)) < simd_length(centers[$1] - SIMD3(0.5, 0.5, 0.5)) })
            let quad = shape.faces[extended]
            let normal = simd_normalize(simd_cross(quad[1] - quad[0], quad[2] - quad[0]))
            let p = centers[extended] + normal * 0.01
            XCTAssertEqual(
                try XCTUnwrap(
                    shape.intersection(
                        origin: SIMD3(Double(p.x), Double(p.y), Double(p.z)), direction: SIMD3(-Double(normal.x), -Double(normal.y), -Double(normal.z)))),
                0.01, accuracy: 0.00001)
            XCTAssertEqual(saved.data, original)
            XCTAssertEqual(saved.data["UUID"], .ints([1, 2, 3, 4]))
            XCTAssertEqual(saved.data["Foreign"]?["Empty"], .list(type: 4, []))
        }
    }

    private func reference() throws -> Native {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeShulkerPoses", withExtension: "json", subdirectory: "Fixtures"))
        let value = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(value.version, "1.21.1")
        XCTAssertEqual(value.clientSha256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        return value
    }

    private func applying(_ native: NativePart, to original: ModelPart) -> ModelPart {
        ModelPart(
            transform: native.transform, cubes: original.cubes,
            children: Dictionary(
                uniqueKeysWithValues: original.children.map { name, child in
                    (name, native.children[name].map { applying($0, to: child) } ?? child)
                }), visible: native.visible)
    }

    private func matrix(_ values: [Float]) throws -> simd_float4x4 {
        XCTAssertEqual(values.count, 16)
        return simd_float4x4(
            columns: (
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])
            ))
    }

    private func assertEqual(_ actual: simd_float4x4, _ expected: simd_float4x4, _ message: String) {
        for column in 0..<4 { for row in 0..<4 { XCTAssertEqual(actual[column][row], expected[column][row], accuracy: 0.00002, message) } }
    }

    private func packet(_ saved: WorldEntity, materials: MaterialLibrary, animate: Bool = false) throws -> TerrainPacket {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column, animate: animate)
    }

    private func entity(peek: NBT?, face: NBT? = nil, yaw: Float = 0, pitch: Float = 0, id: String = "minecraft:shulker") throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string(id), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
            "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Foreign": .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])]),
        ]
        fields["Peek"] = peek
        fields["AttachFace"] = face
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
