import Assets
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest
import simd

final class SpawnerGeometryTests: XCTestCase {
    private let position = BlockPosition(x: -13, y: 17, z: -11)

    private func models() -> ObjectModels {
        let atlas = ObjectAtlas(
            width: 2, height: 1, pixels: [255, 255, 255, 255, 255, 255, 255, 255],
            tiles: [
                "entity/zombie/zombie": AtlasTile(origin: .zero, size: SIMD2(1, 1)),
                "entity/sheep/sheep": AtlasTile(origin: SIMD2(1, 0), size: SIMD2(1, 1)),
            ])
        let face: [[Float]] = [[-8, -8, 0, 0, 0], [8, -8, 0, 1, 0], [8, 24, 0, 1, 1], [-8, 24, 0, 0, 1]]
        return ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "1.21.1",
            creatures: ["zombie": .init(layer: "ZOMBIE", texture: "entity/zombie/zombie"), "sheep": .init(layer: "SHEEP", texture: "entity/sheep/sheep")],
            models: ["ZOMBIE": [face], "SHEEP": [face]], blocks: [:], bakedBlocks: [:], properties: [:])
    }

    private func data(_ entity: NBT) -> NBT {
        .compound([
            "id": .string("minecraft:mob_spawner"), "x": .int(-13), "y": .int(17), "z": .int(-11), "Delay": .short(20),
            "SpawnData": .compound(["entity": entity, "custom_spawn_rules": .compound(["Foreign": .long(9_007_199_254_740_993)])]),
            "SpawnPotentials": .list(type: 10, [.compound(["weight": .int(7), "data": .compound(["entity": .compound(["id": .string("example:kept")])])])]),
        ])
    }

    private func column(_ data: NBT?, state: String = "minecraft:spawner") -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[3 + 5 * 16 + 256] = 1
        return ChunkColumn(
            address: position.column, dataVersion: 3955,
            sections: [1: SectionPage(y: 1, palette: [.air, BlockState(name: state, properties: [:])], indices: indices)],
            sourceBytes: 0, fingerprint: 0, blockEntities: data.map { [BlockEntity(position: position, data: $0)] } ?? [])
    }

    private func mesh(_ column: ChunkColumn, cells: Set<BlockPosition>? = nil) throws -> TerrainPacket {
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 16, maximumY: 32, sourceFingerprint: 0, approximateStates: [])
        return try ObjectMesher(library: models()).attach(to: empty, column: column, cells: cells)
    }

    func testSavedTypeUsesNativeScaleAndTiltAndRemainsBlockGeometryWithoutChangingNBT() throws {
        for (id, textureStart) in [("minecraft:zombie", Float(0)), ("minecraft:sheep", Float(0.5))] {
            let saved = data(
                .compound([
                    "id": .string(id), "Pos": .list(type: 6, [.double(1000), .double(-200), .double(3000)]),
                    "Rotation": .list(type: 5, [.float(175), .float(80)]), "Foreign": .bytes(Data([1, 2, 253])),
                ]))
            let column = column(saved)
            let packet = try mesh(column)
            let quad = try XCTUnwrap(packet.objects.first, id)
            XCTAssertTrue(packet.objects.allSatisfy(\.valid), id)
            XCTAssertTrue(packet.objects.allSatisfy { !$0.isCreature && $0.billboardIndex == 0 }, id)
            XCTAssertEqual(quad.material.w, quad.block(at: SIMD3(3, 17, 5)).material.w, id)
            XCTAssertEqual(quad.geometry.uv0.x, textureStart, accuracy: 0.001, id)
            let points = packet.objects.flatMap(\.points)
            let height: Float = id == "minecraft:zombie" ? 1.95 : 1.3
            let expected = 2 * 0.53125 / height * cos(Float.pi / 6)
            XCTAssertEqual(points.map(\.y).max()! - points.map(\.y).min()!, expected, accuracy: 0.001, id)
            XCTAssertTrue(packet.entityRanges.isEmpty)
            XCTAssertTrue(packet.effects.isEmpty)
            XCTAssertTrue(packet.issues.isEmpty)
            XCTAssertTrue(packet.approximateStates.isEmpty)
            XCTAssertEqual(column.blockEntities.first?.data, saved)
            XCTAssertTrue(column.entities.isEmpty)
        }
    }

    func testSpawnerTransformMatchesNativeRendererForElevenSizesAndKeepsBabyProportions() throws {
        struct Reference: Decodable {
            struct Profile: Decodable {
                let kind: String
                let baby: Bool
            }
            struct Sample: Decodable {
                let profile: String
                let matrix: [Float]
            }
            let profiles: [String: Profile]
            let samples: [Sample]
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeSpawnerPose", withExtension: "json", subdirectory: "Fixtures"))
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
        XCTAssertEqual(reference.samples.count, 11)
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let empty = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: [], translucent: [], minimumY: 0, maximumY: 0, sourceFingerprint: 0, approximateStates: [])
        for sample in reference.samples {
            let profile = try XCTUnwrap(reference.profiles[sample.profile])
            var fields: [String: NBT] = ["id": .string("minecraft:" + profile.kind)]
            if profile.baby { fields[profile.kind == "zombie" ? "IsBaby" : "Age"] = profile.kind == "zombie" ? .byte(1) : .int(-100) }
            let saved = data(.compound(fields))
            let populated = column(saved)
            let packet = try ObjectMesher(library: library, materials: materials).attach(to: empty, column: populated)
            let entity = WorldEntity(id: "minecraft:" + profile.kind, position: .zero, yaw: 0, data: .compound(fields))
            let source = ChunkColumn(address: empty.address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let original = try ObjectMesher(library: library, materials: materials).attach(to: empty, column: source)
            XCTAssertFalse(original.objects.isEmpty, sample.profile)
            XCTAssertEqual(packet.objects.count, original.objects.count, sample.profile)
            let m = sample.matrix
            XCTAssertEqual(m.count, 16)
            let transform = simd_float4x4(
                SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]), SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15]))
            for (actual, before) in zip(packet.objects, original.objects) {
                for (point, vertex) in zip(actual.points, before.points) {
                    let expected = transform * SIMD4(vertex.x, vertex.y, vertex.z, 1) + SIMD4<Float>(3, 17, 5, 0)
                    for axis in 0..<3 { XCTAssertEqual(point[axis], expected[axis], accuracy: 0.00001, sample.profile) }
                }
            }
            XCTAssertTrue(packet.entityRanges.isEmpty)
            XCTAssertTrue(packet.objects.allSatisfy { !$0.isCreature && $0.billboardIndex == 0 })
            XCTAssertEqual(populated.blockEntities.first?.data, saved)
        }
    }

    func testUnknownTypeUsesAnOutlineAndInvalidDataReportsTheSpawnerWithoutInventingAMob() throws {
        let saved = data(.compound(["id": .string("example:zombie"), "Foreign": .long(42)]))
        let unknown = try mesh(column(saved))
        XCTAssertEqual(unknown.objects.count, 24)
        XCTAssertTrue(unknown.approximateStates.contains("Entity: example:zombie"))
        XCTAssertTrue(unknown.issues.contains { $0.contains("Spawner at -13, 17, -11") && $0.contains("example:zombie") })
        for entity in [NBT.compound(["Health": .float(7)]), .string("invalid")] {
            let broken = data(entity)
            let column = column(broken)
            let packet = try mesh(column)
            XCTAssertTrue(packet.objects.isEmpty)
            XCTAssertTrue(packet.issues.contains { $0.contains("SpawnData.entity") })
            XCTAssertEqual(column.blockEntities.first?.data, broken)
        }
        XCTAssertTrue(try mesh(column(nil)).objects.isEmpty)
        XCTAssertTrue(try mesh(column(saved, state: "example:spawner")).objects.isEmpty)
        XCTAssertTrue(try mesh(column(saved), cells: [.zero]).objects.isEmpty)
    }
}
