import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest

final class VillagerClothingTests: XCTestCase {
    private static let resources = Result { try TestResources.java1211Materials() }

    func testSavedBiomeProfessionAndLevelReachTheWorldPreviewAndTextureInspection() throws {
        let materials = try Self.resources.get()
        let models = try XCTUnwrap(materials.objects)
        for kind in ["villager", "zombie_villager"] {
            for biome in ["plains", "taiga", "savanna"] {
                for profession in ["none", "nitwit", "farmer"] {
                    for level in [1, 5] {
                        for baby in [false, true] {
                            let node: NBT = .compound([
                                "id": .string("minecraft:" + kind),
                                "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                                "Age": .int(baby ? -24000 : 0), "IsBaby": .byte(baby ? 1 : 0),
                                "VillagerData": .compound([
                                    "type": .string("minecraft:" + biome), "profession": .string("minecraft:" + profession), "level": .int(Int32(level)),
                                ]),
                                "Foreign": .long(9_007_199_254_740_993),
                            ])
                            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
                            let prefix = "entity/" + kind + "/"
                            var expected: Set<String> = [prefix + kind, prefix + "type/" + biome]
                            if !baby, profession != "none" {
                                expected.insert(prefix + "profession/" + profession)
                                if profession != "nitwit" { expected.insert(prefix + "profession_level/" + (level == 1 ? "stone" : "diamond")) }
                            }
                            let context = "\(kind), \(biome), \(profession), level=\(level), baby=\(baby)"
                            let column = ChunkColumn(
                                address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
                            let empty = TerrainPacket(
                                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
                            for animated in [false, true] {
                                let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column, animate: animated)
                                let actual = Set(
                                    packet.objects.compactMap { quad in
                                        Self.texture(
                                            (quad.geometry.uv0 + quad.geometry.uv1 + quad.geometry.uv2 + quad.geometry.uv3) / 4, models: models,
                                            choices: expected)
                                    })
                                XCTAssertEqual(actual, expected, context + ", animated=\(animated)")
                                XCTAssertTrue(packet.issues.isEmpty, context)
                            }
                            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
                            let actual = Set(mesh.faces.compactMap { Self.texture($0.uv.reduce(.zero, +) / 4, models: models, choices: expected) })
                            XCTAssertEqual(actual, expected, context)
                            XCTAssertEqual(ResourceTextureNames.entity(entity, materials: materials), expected, context)
                            XCTAssertEqual(entity.data, node, context)
                        }
                    }
                }
            }
        }
    }

    func testHatRulesLevelClampingAndIconsFollowTheSavedAppearance() throws {
        var models = try XCTUnwrap(Self.resources.get().objects)
        func entity(_ biome: String, _ profession: String, level: Int = 1) throws -> WorldEntity {
            try XCTUnwrap(
                WorldEntity.read(
                    .list(
                        type: 10,
                        [
                            .compound([
                                "id": .string("minecraft:villager"),
                                "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                                "VillagerData": .compound([
                                    "type": .string("minecraft:" + biome), "profession": .string("minecraft:" + profession), "level": .int(Int32(level)),
                                ]),
                            ])
                        ])
                ).first)
        }
        XCTAssertEqual(VillagerClothing(try entity("desert", "butcher"), models: models)?.layers.first?.hidesHead, true)
        XCTAssertEqual(VillagerClothing(try entity("plains", "butcher"), models: models)?.layers.first?.hidesHead, false)
        XCTAssertEqual(VillagerClothing(try entity("taiga", "farmer"), models: models)?.layers.first?.hidesHead, true)
        XCTAssertEqual(VillagerClothing(try entity("desert", "none"), models: models)?.layers.first?.hidesHead, false)
        models.villagerHats["entity/villager/type/plains"] = .full
        XCTAssertEqual(VillagerClothing(try entity("plains", "butcher"), models: models)?.layers.first?.hidesHead, true)
        for (level, badge) in [(0, "stone"), (2, "iron"), (3, "gold"), (4, "emerald"), (6, "diamond")] {
            XCTAssertEqual(
                VillagerClothing(try entity("taiga", "farmer", level: level), models: models)?.layers.last?.texture, "entity/villager/profession_level/" + badge
            )
        }
        let farmer = try entity("plains", "farmer")
        let librarian = try entity("plains", "librarian")
        XCTAssertNotEqual(EntityIcons.key(farmer, models: models), EntityIcons.key(librarian, models: models))
        let first = try XCTUnwrap(EntityIcons.icon(farmer, models: models))
        let second = try XCTUnwrap(EntityIcons.icon(librarian, models: models))
        XCTAssertNotEqual(first, second)
    }

    func testUnknownClothingIsReportedWithoutChangingVillagerData() throws {
        let materials = try Self.resources.get()
        let models = try XCTUnwrap(materials.objects)
        let node: NBT = .compound([
            "id": .string("minecraft:villager"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "VillagerData": .compound(["type": .string("example:taiga"), "profession": .string("minecraft:none"), "Foreign": .long(9_007_199_254_740_993)]),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: models, materials: materials).attach(to: empty, column: column)
        XCTAssertTrue(packet.issues.contains { $0.contains("example:taiga") })
        XCTAssertFalse(packet.objects.isEmpty)
        XCTAssertEqual(entity.data, node)
        XCTAssertEqual(ResourceTextureNames.entity(entity, materials: materials), ["entity/villager/villager"])
    }

    private static func texture(_ point: SIMD2<Float>, models: ObjectModels, choices: Set<String>) -> String? {
        let pixel = point * SIMD2(Float(models.atlas.width), Float(models.atlas.height))
        return choices.first { name in
            guard let tile = models.atlas.tiles[name] else { return false }
            return pixel.x >= tile.origin.x && pixel.y >= tile.origin.y && pixel.x <= tile.origin.x + tile.size.x && pixel.y <= tile.origin.y + tile.size.y
        }
    }
}
