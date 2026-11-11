import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Meshing

final class EndermanCarriedBlockTests: XCTestCase {
    private struct NativeLayer: Decodable { let endermanCarriedBlockTransform: [Float] }

    func testCarriedBlockDefaultsUseThePreparedCatalogAndKeepExplicitProperties() {
        let catalog = BlockCatalog(
            version: "prepared", dataVersion: 3955,
            blocks: ["minecraft:grass_block": .init(defaults: ["snowy": "true"], properties: ["snowy": ["false", "true"]])])
        let saved = NBT.compound(["Name": .string("minecraft:grass_block")])
        XCTAssertEqual(EndermanPose.block(saved, catalog: catalog)?.properties, ["snowy": "true"])
        let explicit = NBT.compound(["Name": .string("minecraft:grass_block"), "Properties": .compound(["snowy": .string("false")])])
        XCTAssertEqual(EndermanPose.block(explicit, catalog: catalog)?.properties, ["snowy": "false"])
        XCTAssertNil(EndermanPose.block(.compound(["Name": .string("example:unknown")]), catalog: catalog))
    }

    func testCarriedBlockLayerMatchesNativeRendererAtDifferentSavedYaws() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSavedAnimalPoses", withExtension: "json", subdirectory: "Fixtures"))
        let reference = try JSONDecoder().decode(NativeLayer.self, from: Data(contentsOf: url)).endermanCarriedBlockTransform
        XCTAssertEqual(reference.count, 16)
        for column in 0..<4 {
            for row in 0..<4 { XCTAssertEqual(EndermanPose.blockTransform[column][row], reference[column * 4 + row], accuracy: 0.000001) }
        }
        let matrix = simd_float4x4(
            columns: (
                SIMD4(reference[0], reference[1], reference[2], reference[3]), SIMD4(reference[4], reference[5], reference[6], reference[7]),
                SIMD4(reference[8], reference[9], reference[10], reference[11]), SIMD4(reference[12], reference[13], reference[14], reference[15])
            ))
        let saved: NBT = .compound(["Name": .string("minecraft:oak_log"), "Properties": .compound(["axis": .string("x")])])
        let block = try XCTUnwrap(EndermanPose.block(saved))
        let original = try XCTUnwrap(EntityItems(library: models, materials: materials).block(block))
        XCTAssertFalse(original.isEmpty)
        for yaw: Float in [0, 90, 237] {
            let entity = try entity(saved, yaw: yaw)
            let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
            let packet = try packet(entity, materials: materials)
            let rendered = Array(packet.objects.suffix(original.count))
            let placement = appearance.placement(yaw: yaw)
            for (source, actual) in zip(original, rendered) {
                for (vertex, point) in zip(source.points, actual.points) {
                    let native = matrix * SIMD4(vertex.x + 0.5, vertex.y, vertex.z + 0.5, 1)
                    let expected = placement.point(SIMD3(native.x, native.y, native.z) * 16) + SIMD3<Float>(0.5, 0, 0.5)
                    for i in 0..<3 { XCTAssertEqual(point[i], expected[i], accuracy: 0.000001) }
                }
                XCTAssertEqual(source.geometry.uv0, actual.geometry.uv0)
                XCTAssertEqual(source.material.x, actual.material.x)
                XCTAssertTrue(actual.isCreature)
            }
            let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
            let face = try XCTUnwrap(rendered.first).points.map { SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)) }
            let center = face.reduce(SIMD3<Double>.zero, +) / 4
            let normal = simd_normalize(simd_cross(face[1] - face[0], face[2] - face[0]))
            XCTAssertEqual(try XCTUnwrap(shape.intersection(origin: center + normal * 0.01, direction: -normal)), 0.01, accuracy: 0.00001)
            XCTAssertTrue(packet.issues.isEmpty)
            XCTAssertEqual(entity.data["carriedBlockState"], saved)
        }
    }

    func testUnknownAndMalformedCarriedBlocksKeepSavedDataAndShowIssuesAndOutlines() throws {
        let materials = try TestResources.java1211Materials()
        let cases: [NBT] = [
            .string("minecraft:stone"), .compound([:]), .compound(["Name": .string("example:stone")]),
            .compound(["Name": .string("minecraft:missing_block")]),
            .compound(["Name": .string("minecraft:oak_log"), "Properties": .compound(["axis": .string("diagonal")])]),
            .compound(["Name": .string("minecraft:stone"), "Properties": .int(1)]),
            .compound(["Name": .string("minecraft:stone"), "Properties": .compound(["Foreign": .long(9_007_199_254_740_993)])]),
        ]
        let standing = try packet(entity(nil), materials: materials)
        for saved in cases {
            let entity = try entity(saved)
            let packet = try packet(entity, materials: materials)
            XCTAssertFalse(EndermanPose.carrying(entity.data))
            XCTAssertEqual(packet.objects.count, standing.objects.count + 24)
            XCTAssertTrue(packet.issues.contains { $0.contains("Carried block preview unavailable") })
            XCTAssertTrue(packet.objects.allSatisfy(\.valid))
            XCTAssertEqual(entity.data["carriedBlockState"], saved)
        }
        for name in ["minecraft:air", "minecraft:cave_air", "minecraft:void_air"] {
            let entity = try entity(.compound(["Name": .string(name)]))
            let packet = try packet(entity, materials: materials)
            XCTAssertFalse(EndermanPose.carrying(entity.data))
            XCTAssertEqual(packet.objects.count, standing.objects.count)
            XCTAssertTrue(packet.issues.isEmpty)
        }
    }

    func testCarryingLocksArmsAndTheirItemAnchorsWhileInvisibleBodyKeepsItsBlockLayer() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let root = try XCTUnwrap(models.parts["ENDERMAN"])
        let saved: NBT = .compound(["Name": .string("minecraft:grass_block"), "Foreign": .list(type: 4, [])])
        let entity = try entity(saved)
        guard case .compound(var equipped) = entity.data else { return XCTFail("Invalid fixture") }
        equipped["HandItems"] = .list(type: 10, [.compound(["id": .string("minecraft:stone"), "Count": .byte(1)]), .compound([:])])
        for name in ["left_arm", "right_arm"] {
            let plain = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: entity.data))
            let held = try XCTUnwrap(ArticulatedModel.anchor(root, name: name, data: .compound(equipped)))
            XCTAssertEqual(plain, held)
            XCTAssertNil(ArticulatedModel.motion(root, name: name, data: .compound(equipped), supportsReaction: false))
            let reaction = try XCTUnwrap(ArticulatedModel.motion(root, name: name, data: .compound(equipped)))
            XCTAssertEqual(EntityMotion.sample(reaction, at: 2).matrix, matrix_identity_float4x4)
            XCTAssertNotEqual(EntityMotion.sample(reaction, at: 2, clip: .death, clipTime: 1).matrix, matrix_identity_float4x4)
        }
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let animated = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, animate: true)
        for time in [0.0, 0.5, 2.0] {
            for motion in animated.motions {
                let pose = EntityMotion.sample(motion, at: time).matrix
                for column in 0..<4 {
                    for row in 0..<4 { XCTAssertEqual(pose[column][row], matrix_identity_float4x4[column][row], accuracy: 0.00001) }
                }
            }
        }
        equipped.removeValue(forKey: "HandItems")
        equipped["Invisible"] = .byte(1)
        let invisible = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(equipped)])).first)
        let block = try XCTUnwrap(EntityItems(library: models, materials: materials).block(try XCTUnwrap(EndermanPose.block(saved))))
        XCTAssertEqual(try packet(invisible, materials: materials).objects.count, block.count)
        XCTAssertEqual(entity.data["carriedBlockState"], saved)
    }

    private func packet(_ entity: WorldEntity, materials: MaterialLibrary) throws -> TerrainPacket {
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
    }

    private func entity(_ saved: NBT?, yaw: Float = 0) throws -> WorldEntity {
        var fields: [String: NBT] = [
            "id": .string("minecraft:enderman"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Rotation": .list(type: 5, [.float(yaw), .float(0)]),
        ]
        fields["carriedBlockState"] = saved
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
    }
}
