import Assets
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

final class EntityEffectTests: XCTestCase {
    func testEffectsBeyondThePreviewBudgetKeepVisibleBoundsAndOneExplanation() throws {
        let library = ObjectModels(
            glyphs: [:], atlas: ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: [:]),
            fingerprint: Data(), version: "1.21.1", creatures: [:], models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        let nodes: [NBT] = (0..<(EntityEffect.columnLimit + 2)).map { index in
            .compound([
                "id": .string(index.isMultiple(of: 2) ? "minecraft:area_effect_cloud" : "minecraft:lightning_bolt"),
                "UUID": .ints([1, 2, 3, Int32(index)]), "Pos": .list(type: 6, [.double(1), .double(64), .double(1)]), "Foreign": .long(9),
            ])
        }
        let entities = try WorldEntity.read(.list(type: 10, nodes))
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: entities)
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: library).attach(to: empty, column: column)
        XCTAssertEqual(packet.effects.count, EntityEffect.columnLimit)
        XCTAssertEqual(packet.entityRanges.count, 2)
        XCTAssertEqual(packet.objects.count, 48)
        XCTAssertEqual(packet.issues.count, 1)
        XCTAssertTrue(packet.issues.contains { $0.contains("Effect preview budget") && $0.contains("All records are kept") })
        XCTAssertEqual(column.entities.map(\.data), nodes)
    }

    func testEffectMetadataIsBoundedAndDoesNotChangeSavedEntityData() throws {
        let data: NBT = .compound([
            "id": .string("minecraft:area_effect_cloud"), "Pos": .list(type: 6, [.double(1.25), .double(64), .double(-9.5)]),
            "Radius": .float(500), "Color": .int(0x22bb55), "Foreign": .long(9_007_199_254_740_993),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let effect = try XCTUnwrap(EntityEffect.read(entity))
        XCTAssertTrue(effect.valid)
        XCTAssertEqual(effect.radius, 16)
        XCTAssertEqual(effect.position, entity.position)
        XCTAssertEqual(effect.color.y, Float(0xbb) / 255, accuracy: 0.001)
        XCTAssertEqual(entity.data, data)
        XCTAssertEqual(try JSONDecoder().decode(EntityEffect.self, from: JSONEncoder().encode(effect)), effect)
        XCTAssertEqual(effect.translated(SIMD3(4, 5, 6)).position, entity.position + SIMD3(4, 5, 6))
        XCTAssertNotNil(EntityBounds.box(entity))
        XCTAssertFalse(EntityEffect.supports("minecraft:marker"))
        XCTAssertFalse(EntityEffect.supports("mod:lightning_bolt"))
    }
}
