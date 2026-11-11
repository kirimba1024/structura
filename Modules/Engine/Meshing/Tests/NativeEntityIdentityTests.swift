import Assets
import Foundation
import Meshing
import WorldModel
import XCTest

final class NativeEntityIdentityTests: XCTestCase {
    private func models() -> ObjectModels {
        let tile = AtlasTile(origin: .zero, size: SIMD2(1, 1))
        let atlas = ObjectAtlas(
            width: 3, height: 1, pixels: Array(repeating: [UInt8(255), 255, 255, 255], count: 3).flatMap { $0 },
            tiles: [
                "entity/minecart": tile, "entity/chicken": tile, "item/diamond_sword": tile,
                "models/armor/diamond_layer_1": .init(origin: SIMD2(1, 0), size: SIMD2(1, 1)),
                "trims/models/armor/sentry_copper": .init(origin: SIMD2(2, 0), size: SIMD2(1, 1)),
            ])
        let face: [[Float]] = [[0, 0, 0, 0, 0], [16, 0, 0, 1, 0], [16, 16, 0, 1, 1], [0, 16, 0, 0, 1]]
        let head = ModelPart(transform: [0, 0, 0, 0, 0, 0, 1, 1, 1], cubes: [.init(quads: [face])], children: [:])
        let armor = ModelPart(transform: [0, 0, 0, 0, 0, 0, 1, 1, 1], cubes: [], children: ["head": head])
        return ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "1.21.1",
            creatures: ["chicken": .init(layer: "CHICKEN", texture: "entity/chicken")],
            models: ["MINECART": [face], "CHEST_MINECART": [face], "CHICKEN": [face], "CHICKEN_OUTER_ARMOR": [face]], parts: ["CHICKEN_OUTER_ARMOR": armor],
            blocks: [:], bakedBlocks: [:], properties: [:])
    }

    private func entity(_ id: String, fields: [String: NBT] = [:]) throws -> WorldEntity {
        var fields = fields
        fields["id"] = .string(id)
        fields["Pos"] = .list(type: 6, [.double(0.5), .double(0), .double(0.5)])
        let data: NBT = .compound(fields)
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
    }

    func testForeignAndUnknownEntitiesKeepVisibleBoundsAndTheirOriginalData() throws {
        let library = models()
        for id in ["example:minecart", "example:chest_minecart", "minecraft:unknown_minecart", "example:chicken", "minecraft:cow"] {
            let entity = try entity(id)
            XCTAssertNil(EntityAppearance(entity, models: library), id)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: library).attach(to: empty, column: column)
            XCTAssertTrue(packet.approximateStates.contains("Entity: " + id), id)
            XCTAssertFalse(packet.objects.isEmpty, id)
            XCTAssertEqual(packet.objects.count, 24, id)
            XCTAssertTrue(packet.objects.allSatisfy(\.valid), id)
            let points = packet.objects.flatMap { $0.points }
            XCTAssertGreaterThan(points.map(\.x).max()! - points.map(\.x).min()!, 0.5, id)
            XCTAssertGreaterThan(points.map(\.z).max()! - points.map(\.z).min()!, 0.5, id)
            XCTAssertTrue(packet.issues.contains { $0.contains(id) && $0.contains("outline") }, id)
            XCTAssertEqual(entity.data["id"], .string(id))
            XCTAssertEqual(packet.entityRanges.count, 1, id)
        }
    }

    func testFireworkWithoutAnItemTextureUsesItsEffectWithoutAnUnknownModel() throws {
        let entity = try entity("minecraft:firework_rocket", fields: ["Foreign": .long(9_007_199_254_740_993)])
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: models()).attach(to: empty, column: column)
        XCTAssertTrue(packet.objects.isEmpty)
        XCTAssertTrue(packet.approximateStates.isEmpty)
        XCTAssertEqual(packet.effects.count, 1)
        XCTAssertEqual(packet.effects.first?.kind, .firework)
        XCTAssertTrue(packet.issues.contains { $0.contains("minecraft:firework_rocket") && $0.contains("effect preview") })
        XCTAssertEqual(column.entities.first?.data, entity.data)
    }

    func testMissingItemsAndBlockModelsStayVisibleWithoutChangingTheirNBT() throws {
        for (id, key, data) in [
            ("minecraft:item", "Item", NBT.compound(["id": .string("example:unavailable"), "count": .int(12)])),
            ("minecraft:falling_block", "BlockState", .compound(["Name": .string("example:unavailable")])),
            ("minecraft:block_display", "block_state", .compound(["Name": .string("example:unavailable")])),
        ] {
            let entity = try entity(id, fields: [key: data, "Foreign": .long(9_007_199_254_740_993)])
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: models()).attach(to: empty, column: column)
            XCTAssertEqual(packet.objects.count, 24, id)
            XCTAssertTrue(packet.objects.allSatisfy(\.valid), id)
            XCTAssertTrue(packet.approximateStates.contains("Entity: " + id), id)
            XCTAssertTrue(packet.issues.contains { $0.contains(id) }, id)
            XCTAssertEqual(column.entities.first?.data, entity.data)
        }
    }

    func testKnownVanillaMinecartsAndItemsRetainTheirNativeGeometry() throws {
        let library = models()
        for id in ["minecraft:minecart", "minecraft:chest_minecart", "minecraft:chicken"] {
            XCTAssertNotNil(EntityAppearance(try entity(id), models: library), id)
        }
        let items = EntityItems(library: library, materials: nil)
        XCTAssertFalse(try XCTUnwrap(items.stack(.compound(["id": .string("minecraft:diamond_sword")]))).isEmpty)
        XCTAssertNil(items.stack(.compound(["id": .string("example:diamond_sword")])))
    }

    func testForeignArmorTrimUsesNoVanillaTextureAndKeepsTheArmor() throws {
        let library = models()
        let variants: [(NBT, NBT, Bool)] = [
            (.string("minecraft:sentry"), .string("minecraft:copper"), true),
            (.string("example:sentry"), .string("minecraft:copper"), false),
            (.string("minecraft:sentry"), .string("example:copper"), false),
            (.compound(["asset_id": .string("example:sentry")]), .compound(["asset_name": .string("copper")]), false),
        ]
        for (pattern, material, known) in variants {
            let trim: NBT = .compound(["pattern": pattern, "material": material])
            let item: NBT = .compound([
                "id": .string("minecraft:diamond_helmet"), "Count": .byte(1),
                "components": .compound(["minecraft:trim": trim]),
            ])
            let entity = try entity("minecraft:chicken", fields: ["ArmorItems": .list(type: 10, [.compound([:]), .compound([:]), .compound([:]), item])])
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: library).attach(to: empty, column: column)
            XCTAssertTrue(packet.objects.contains { $0.geometry.uv0.x >= 1.0 / 3.0 && $0.geometry.uv0.x < 2.0 / 3.0 })
            XCTAssertEqual(packet.objects.contains { $0.geometry.uv0.x >= 2.0 / 3.0 }, known)
            XCTAssertEqual(packet.approximateStates.contains { $0.hasPrefix("Armor trim:") }, !known)
            XCTAssertEqual(entity.data["ArmorItems"]?.items.last?["components"]?["minecraft:trim"], trim)
        }
    }

    func testAnItemInAnArmorSlotCannotBecomeArmorOfItsNamePrefix() throws {
        let library = models()
        for id in ["minecraft:diamond_sword", "example:diamond_helmet", "minecraft:diamond_boots", "minecraft:diamond_helmet"] {
            let stack: NBT = .compound(["id": .string(id), "Count": .byte(1), "Foreign": .long(7)])
            let entity = try entity("minecraft:chicken", fields: ["ArmorItems": .list(type: 10, [.compound([:]), .compound([:]), .compound([:]), stack])])
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let packet = try ObjectMesher(library: library).attach(to: empty, column: column)
            let known = id == "minecraft:diamond_helmet"
            XCTAssertEqual(packet.objects.count, known ? 2 : 1, id)
            XCTAssertEqual(packet.issues.contains { $0.contains(id) && $0.contains("Saved equipment is kept") }, !known, id)
            XCTAssertEqual(column.entities.first?.data, entity.data)
        }
    }
}
