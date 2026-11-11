import Assets
import CryptoKit
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest

final class NativeEntityLayerTests: XCTestCase {
    private struct Native: Decodable {
        private enum CodingKeys: String, CodingKey {
            case version
            case clientSha1 = "client_sha1"
            case breeze
            case frog
            case slime
        }

        struct Layer: Decodable {
            private enum CodingKeys: String, CodingKey {
                case quads
                case surfaceFlags = "surface_flags"
                case sha256CanonicalFaces = "sha256_canonical_faces"
                case croakingVisible = "croaking_visible"
            }

            let quads: Int
            let surfaceFlags: UInt32
            let sha256CanonicalFaces: String?
            let croakingVisible: Bool?
        }
        let version: String
        let clientSha1: String
        let breeze: [String: Layer]
        let frog: [String: Layer]
        let slime: [String: Layer]
    }

    func testNeutralPartsAndUVsMatchFinalNativeLayerCaptures() throws {
        let native = try native()
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        XCTAssertEqual(native.version, "1.21.1")
        XCTAssertEqual(native.clientSha1, "30c73b1c5da787909b2f73340419fdf13b9def88")
        let breeze = try XCTUnwrap(models.parts["BREEZE"])
        let wind = try XCTUnwrap(models.parts["BREEZE_WIND"])
        let data: NBT = .compound(["id": .string("minecraft:breeze")])
        try matches(
            ArticulatedModel.geometry(breeze, data: data, only: ["head", "rods"], hiddenParts: ["eyes"], animate: false).map(\.vertices), native.breeze["base"])
        try matches(ArticulatedModel.faces(breeze, data: data, only: ["head"]), native.breeze["eyes"])
        try matches(ArticulatedModel.faces(wind, data: data, only: ["wind_body"]), native.breeze["wind"])
        for (key, layer) in [("SLIME", "inner"), ("SLIME_OUTER", "outer")] {
            try matches(ArticulatedModel.faces(try XCTUnwrap(models.parts[key]), data: .compound([:])), native.slime[layer])
        }
        let frog = try XCTUnwrap(models.parts["FROG"])
        let settled = ArticulatedModel.faces(frog, data: .compound(["id": .string("minecraft:frog")]))
        try matches(settled, native.frog["neutral"])
        XCTAssertEqual(native.frog["neutral"]?.croakingVisible, false)
        XCTAssertEqual(native.frog["croaking_animation_started"]?.croakingVisible, true)
        XCTAssertEqual(ArticulatedModel.faces(frog, data: .compound([:])).count, native.frog["croaking_animation_started"]?.quads)
        XCTAssertEqual(ArticulatedModel.faces(frog, data: .compound([:])).count - settled.count, 6)
        XCTAssertFalse(ArticulatedModel.faces(frog, data: .compound(["id": .string("minecraft:frog")]), only: ["tongue"]).isEmpty)
    }

    func testWorldCardPreviewAndPickingKeepNativeLayersMaterialsAndSavedData() throws {
        let native = try native()
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        for (kind, count, blend, emissive) in [("breeze", 96, 96, 24), ("slime", 30, 6, 0), ("frog", 90, 0, 0)] {
            let saved = try entity(kind)
            let original = saved.data
            let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
            XCTAssertEqual(mesh.faces.count, count, kind)
            XCTAssertTrue(mesh.limitations.isEmpty, kind)
            XCTAssertEqual(mesh.faces.filter { $0.material.alpha == .blend }.count, blend, kind)
            XCTAssertEqual(mesh.faces.filter { $0.material.emissive }.count, emissive, kind)
            XCTAssertEqual(mesh.faces.filter { !$0.material.shaded }.count, kind == "breeze" ? 42 : 0, kind)
            XCTAssertEqual(mesh.faces.filter { !$0.material.usesHurtOverlay }.count, kind == "breeze" ? 42 : 0, kind)
            XCTAssertTrue(mesh.faces.allSatisfy { !$0.singleSided && $0.lowAlphaCutoff && !$0.material.mipmapped }, kind)
            let expected = kind == "breeze" ? native.breeze : kind == "slime" ? native.slime : ["body": try XCTUnwrap(native.frog["neutral"])]
            for layer in expected.values { XCTAssertTrue(mesh.faces.contains { $0.material.flags == layer.surfaceFlags }, kind) }
            let card = try SelectionModel.build(mesh, materials: materials)
            let preview = try EntityPreview.build(before: saved, after: saved, materials: materials)
            XCTAssertEqual(card.translucent.count, blend * 6, kind)
            let vertices = card.opaque + card.translucent + card.overlays
            XCTAssertEqual(vertices.filter { UInt32($0.position.w) & RenderSurfaceEmissive != 0 }.count, emissive * 6, kind)
            XCTAssertEqual(preview.geometry.vertices.count, count * 6, kind)
            let shape = try XCTUnwrap(EntityShape.build(saved, materials: materials))
            XCTAssertEqual(shape.faces, mesh.faces.map { Array($0.points) }, kind)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
            let packet = try ObjectMesher(library: models, materials: materials).attach(
                to: .init(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 80, sourceFingerprint: 0, approximateStates: []),
                column: column)
            XCTAssertEqual(packet.objects.count, count, kind)
            XCTAssertEqual(packet.objects.map(\.surface), mesh.faces.map(\.material), kind)
            XCTAssertEqual(packet.objects.map(\.surfaceLayer), mesh.faces.map(\.layer), kind)
            XCTAssertEqual(saved.data, original)
            XCTAssertEqual(saved.data["Foreign"], .long(9_007_199_254_740_993))
        }
    }

    func testLightingFlagsKeepMotionTexturesAndAllEightLayerBitsWithoutGrowingTheQuad() throws {
        let materials = MaterialLibrary(textures: [.init(name: "white", rgba: Array(repeating: 255, count: 1024))], layers: [:])
        for surface in [
            SurfaceMaterial(alpha: .blend, cutoff: 0.1, emissive: true, fadesToBlack: true),
            .init(alpha: .blend, cutoff: 0.1, shaded: false, fadesToBlack: true, hurtOverlay: false),
        ] {
            let object = ObjectQuad(points: [.zero, .init(1, 0, 0), .init(1, 1, 0), .init(0, 1, 0)], uv: [.zero, .zero, .zero, .zero], surface: surface)
                .textured(0).creature().lit(0).motion(3).layered(255).translated(.init(2, 3, 4)).rotated(degrees: 90)
            XCTAssertEqual(object.surface, surface)
            XCTAssertEqual(object.texture, 0)
            XCTAssertTrue(object.isCreature)
            XCTAssertEqual(object.motionIndex, 3)
            XCTAssertEqual(object.surfaceLayer, 255)
            XCTAssertEqual(object.motion(.max).motionIndex, RenderObjectMotionMask)
            let face = SurfaceMesh.unpack(object, offset: .zero)
            XCTAssertEqual(face.material, surface)
            XCTAssertEqual(face.color.x, surface.shaded ? object.geometry.p0.w : 1)
            let selection = try SelectionModel.build(.init(faces: [face], limitations: []), materials: materials)
            let flags = try XCTUnwrap(selection.translucent.first).position.w
            XCTAssertEqual(UInt32(exactly: flags), surface.flags | 255 << RenderPreviewLayerShift)
            XCTAssertEqual(MemoryLayout<ObjectQuad>.stride, 112)
        }
    }

    private func native() throws -> Native {
        let path = try TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeEntityLayers.json")
        return try JSONDecoder().decode(Native.self, from: Data(contentsOf: path))
    }

    private func matches(_ faces: [[[Float]]], _ capture: Native.Layer?, file: StaticString = #filePath, line: UInt = #line) throws {
        let capture = try XCTUnwrap(capture, file: file, line: line)
        XCTAssertEqual(faces.count, capture.quads, file: file, line: line)
        let canonical = faces.map { face in
            let points = face.map { $0.map { String(Int(($0 * 1000).rounded(.toNearestOrEven))) }.joined(separator: ",") }
            return (0..<4).map { (Array(points[$0...]) + Array(points[..<$0])).joined(separator: ";") }.min()!
        }.sorted().joined(separator: "\n")
        let digest = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, capture.sha256CanonicalFaces, file: file, line: line)
    }

    private func entity(_ kind: String) throws -> WorldEntity {
        try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
                            "Pos": .list(type: 6, [.double(8), .double(64), .double(8)]), "Foreign": .long(9_007_199_254_740_993),
                        ])
                    ])
            ).first)
    }
}
