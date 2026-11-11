import Assets
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class ResourceMeaningTests: XCTestCase {
    func testInstalledClientRegistryIDsAreIndexedWithTheirKindsAndEveryIDIsSearchable() throws {
        let expected = try JSONDecoder().decode(
            [String: [String]].self,
            from: Data(
                contentsOf:
                    TestResources.repositoryURL("fixtures/client-resource-ids-1.21.1.json")))
        let guide = try XCTUnwrap(TestResources.java1211Materials().guide)
        var counts: [String: Int] = [:]
        for (kind, identifiers) in expected {
            let actual = Set(guide.entries.filter { $0.kinds.contains(kind) }.map(\.id))
            XCTAssertTrue(Set(identifiers).subtracting(actual).isEmpty, "Missing \(kind): \(Set(identifiers).subtracting(actual).sorted())")
            XCTAssertTrue(actual.subtracting(identifiers).isEmpty, "Unexpected \(kind): \(actual.subtracting(identifiers).sorted())")
            counts[kind] = actual.count
        }
        for entry in guide.entries {
            XCTAssertEqual(guide.search(entry.id, limit: 1).first?.id, entry.id)
            for kind in entry.kinds {
                XCTAssertEqual(guide.search(entry.id, kind: kind, limit: 1).first?.id, entry.id, kind)
            }
        }
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let report: [String: Any] = [
                "registry_counts": counts, "unique_entries": guide.entries.count,
                "entries_without_articles": guide.entries.filter { $0.description.isEmpty }.count,
                "ids": guide.entries.map(\.id),
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("resource-index-audit.json"))
        }
    }

    func testResourceIndexIncludesPackNamespacesEffectsAndCanonicalEntityAliasesWithoutArticles() throws {
        let client = try TestResources.archive([
            (
                "assets/minecraft/lang/en_us.json",
                Data(
                    #"{"entity.minecraft.ghast":"Ghast","entity.minecraft.rabbit":"Rabbit","entity.minecraft.killer_bunny":"The Killer Bunny","effect.minecraft.speed":"Speed","effect.duration.infinite":"∞"}"#
                        .utf8)
            ),
            (
                "assets/example/lang/en_us.json",
                Data(
                    #"{"block.example.beam":"Carved Beam","item.example.wand":"Moon Wand","entity.example.ghast":"Cloud Spirit","effect.example.moonlight":"Moonlight"}"#
                        .utf8)
            ),
            ("assets/example/blockstates/beam.json", Data("{}".utf8)),
            ("assets/example/models/item/wand.json", Data("{}".utf8)),
        ])
        let lower = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json", Data(#"{"entity.minecraft.ghast":"Lower Ghast","effect.minecraft.speed":"Swiftness"}"#.utf8)),
            ("assets/example/lang/en_us.json", Data(#"{"item.example.wand":"Copper Wand"}"#.utf8)),
            ("assets/example/models/item/wand.json", Data(#"{"parent":"minecraft:item/generated"}"#.utf8)),
        ])
        let upperModel = Data(#"{"parent":"minecraft:item/handheld"}"#.utf8)
        let upper = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json", Data(#"{"entity.minecraft.ghast":"Cloud Ghast","entity.example.ghast":"Nimbus Spirit"}"#.utf8)),
            ("assets/example/lang/en_us.json", Data(#"{"item.example.wand":"Star Wand"}"#.utf8)),
            ("assets/example/models/item/wand.json", upperModel),
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-language-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, source) in [("client.zip", client), ("lower.zip", lower), ("upper.zip", upper)] {
            try source.data.write(to: directory.appendingPathComponent(name))
        }
        let archive = try ZipArchive(
            url: directory.appendingPathComponent("client.zip"), packs: ["lower.zip", "upper.zip"].map { directory.appendingPathComponent($0) })
        let guide = try ResourceGuide.load(archive)
        for (id, kind, name) in [
            ("minecraft:ghast", "entity", "Cloud Ghast"), ("minecraft:speed", "effect", "Swiftness"),
            ("example:beam", "block", "Carved Beam"), ("example:wand", "item", "Star Wand"),
            ("example:ghast", "entity", "Nimbus Spirit"), ("example:moonlight", "effect", "Moonlight"),
        ] {
            let entry = try XCTUnwrap(guide.entry(id), id)
            XCTAssertEqual(entry.name, name)
            XCTAssertTrue(entry.kinds.contains(kind))
            XCTAssertEqual(guide.search(id, kind: kind).first?.id, id)
            XCTAssertEqual(guide.search(name, kind: kind).first?.id, id)
        }
        XCTAssertEqual(guide.search("The Killer Bunny", kind: "entity").first?.id, "minecraft:rabbit")
        XCTAssertEqual(guide.search("minecraft:killer_bunny", kind: "entity").first?.id, "minecraft:rabbit")
        XCTAssertNil(guide.entry("minecraft:killer_bunny"))
        XCTAssertNil(guide.entry("duration:infinite"))
        XCTAssertEqual(try archive.read("assets/example/models/item/wand.json"), upperModel)
        XCTAssertTrue(try XCTUnwrap(guide.entry("example:moonlight")).summary.isEmpty)
        XCTAssertNil(guide.entry("example:ghast")?.wiki)
    }

    func testClientBlocksComeFromItsResourcesInsteadOfObsoleteTranslationsOrTheBundledVersion() throws {
        let archive = try TestResources.archive([
            (
                "assets/minecraft/lang/en_us.json",
                Data(
                    #"{"block.minecraft.stone":"Stone","block.minecraft.grass":"Grass","block.minecraft.ominous_banner":"Ominous Banner","block.minecraft.set_spawn":"Set Spawn","block.minecraft.crafter":"Crafter","block.minecraft.unknown_future_block":"Future Block","entity.minecraft.item_frame":"Item Frame"}"#
                        .utf8)
            ),
            ("assets/minecraft/blockstates/stone.json", Data("{}".utf8)),
            ("assets/minecraft/blockstates/unknown_future_block.json", Data("{}".utf8)),
            ("assets/minecraft/blockstates/item_frame.json", Data("{}".utf8)),
            ("assets/example/lang/en_us.json", Data(#"{"block.example.machine.casing":"Machine Casing"}"#.utf8)),
            ("assets/example/blockstates/machine/casing.json", Data("{}".utf8)),
        ])
        let guide = try ResourceGuide.load(archive)
        XCTAssertEqual(Set(guide.entries.map(\.id)), ["minecraft:stone", "minecraft:unknown_future_block", "minecraft:item_frame", "example:machine/casing"])
        XCTAssertEqual(guide.entry("minecraft:item_frame")?.kinds, ["entity"])
        XCTAssertEqual(guide.entry("minecraft:unknown_future_block")?.kinds, ["block"])
        XCTAssertEqual(guide.entry("example:machine/casing")?.name, "Machine Casing")
        XCTAssertEqual(guide.search("Machine Casing").first?.id, "example:machine/casing")
        XCTAssertTrue(try ResourceGuide.catalog.get().entry("crafter")?.kinds.contains("block") == true)
    }

    func testUnknownEntitySummaryIsEmptyAndThreeEditedReferencesComeFromBundledArticles() throws {
        let unknown = ResourceGuide.Entry(id: "example:creature", name: "Unknown Creature", kinds: ["entity"], description: "", tags: [], properties: [:])
        XCTAssertTrue(unknown.summary.isEmpty)
        let archive = try TestResources.archive([
            (
                "assets/minecraft/lang/en_us.json",
                Data(#"{"entity.minecraft.enderman":"Enderman","entity.minecraft.piglin":"Piglin","entity.minecraft.ender_dragon":"Ender Dragon"}"#.utf8)
            )
        ])
        let guide = try ResourceGuide.load(archive)
        for id in ["minecraft:enderman", "minecraft:piglin", "minecraft:ender_dragon"] {
            let entry = try XCTUnwrap(guide.entry(id))
            XCTAssertFalse(entry.summary.isEmpty, id)
            XCTAssertTrue((2...4).contains(entry.facts.count), id)
            XCTAssertEqual(entry.source?.host, "www.minecraft.net")
            XCTAssertFalse(entry.facts.contains { $0.text.contains("placed in the world") }, id)
        }
    }

    func testSavedEntityHealthKeepsPointsAndOnlyReadsAnActualMaximumAttribute() throws {
        func entity(_ attributes: [String: NBT] = [:]) throws -> WorldEntity {
            let fields: [String: NBT] = [
                "id": .string("minecraft:enderman"), "Health": .float(40),
                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            ]
            return try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields.merging(attributes) { _, new in new })])).first)
        }
        let original = try entity()
        let read = ResourceKnowledge.entity(original)
        XCTAssertEqual(read.health, 40)
        XCTAssertNil(read.maximumHealth)
        XCTAssertEqual(read.facts.filter { $0.title == "Health" }.map(\.text), ["40 HP"])
        for (key, value) in [
            ("Attributes", NBT.list(type: 10, [.compound(["Name": .string("minecraft:generic.max_health"), "Base": .double(60)])])),
            ("attributes", NBT.list(type: 10, [.compound(["id": .string("minecraft:max_health"), "base": .double(60)])])),
        ] {
            let selected = try entity([key: value])
            let before = selected.data
            let facts = ResourceKnowledge.entity(selected)
            XCTAssertEqual(facts.maximumHealth, 60)
            XCTAssertEqual(facts.facts.filter { $0.title == "Health" }.map(\.text), ["40 HP"])
            XCTAssertEqual(selected.data, before)
        }
        let invalid = try entity(["Health": .float(-1)])
        XCTAssertNil(ResourceKnowledge.entity(invalid).health)
    }

    func testEmptyBlockCatalogStartsWithCommonMaterialsAndSearchKeepsExactNamespace() throws {
        let guide = try ResourceGuide.catalog.get()
        XCTAssertEqual(
            guide.search("", kind: "block", limit: 5).map(\.id),
            ["minecraft:stone", "minecraft:dirt", "minecraft:grass_block", "minecraft:cobblestone", "minecraft:oak_planks"])
        XCTAssertEqual(guide.search("minecraft:oak_planks", kind: "block", limit: 1).first?.id, "minecraft:oak_planks")
        let custom = ResourceGuide.Entry(id: "example:stone", name: "A custom stone", kinds: ["block"], description: "", tags: [], properties: [:])
        let augmented = ResourceGuide(entries: guide.entries + [custom])
        XCTAssertEqual(augmented.search("example:stone", kind: "block", limit: 1).first?.id, custom.id)
        XCTAssertEqual(augmented.entry(custom.id)?.name, custom.name)
    }

    func testTextureAveragesKeepTransparentSamplesTintAndLibraryOwnershipExact() {
        let state = BlockState(name: "mod:plain", properties: [:])
        let texture = TexturePixels(name: "plain", rgba: [255, 1, 128, 255, 1, 255, 0, 1, 128, 200, 20, 0])
        let materials = MaterialLibrary(textures: [texture], layers: ["mod:plain": 0])
        for face in 0..<6 {
            XCTAssertEqual(materials.averageColor(for: state, face: face), SIMD4(128, 128, 64, 255))
            XCTAssertEqual(materials.averageColor(for: state, face: face, tint: 0), SIMD4(0, 0, 0, 255))
            let expected = SIMD4<UInt8>(
                UInt8(Int(128 * pow(16.0 / 255, 1 / 2.2))),
                UInt8(Int(128 * pow(9.0 / 255, 1 / 2.2))), UInt8(Int(64 * pow(4.0 / 255, 1 / 2.2))), 255)
            XCTAssertEqual(materials.averageColor(for: state, face: face, tint: 0xff04_0910), expected)
        }
        let invisible = MaterialLibrary(textures: [TexturePixels(name: "plain", rgba: [255, 255, 255, 0])], layers: ["mod:plain": 0])
        XCTAssertEqual(invisible.averageColor(for: state), SIMD4(0, 0, 0, 255))
        let replaced = MaterialLibrary(textures: [TexturePixels(name: "plain", rgba: [12, 34, 56, 255])], layers: ["mod:plain": 0])
        XCTAssertEqual(replaced.averageColor(for: state), SIMD4(12, 34, 56, 255))
        XCTAssertEqual(materials.averageColor(for: state), SIMD4(128, 128, 64, 255))
        XCTAssertEqual(MaterialLibrary(textures: [], layers: [:]).averageColor(for: state), SIMD4(255, 0, 255, 255))
    }

    func testModNamesDoNotBorrowVanillaTexturesTintOrTransparency() {
        let names = ["grass_block_side", "grass_block_top", "dirt", "water_still", "oak_leaves", "glass", "oak_planks", "short_grass"]
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "missing", rgba: [255, 0, 255, 255])]
                + names.map {
                    TexturePixels(name: $0, rgba: [255, 255, 255, 255])
                }, layers: Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, UInt16($0.offset + 1)) }))
        for name in ["grass_block", "water", "oak_leaves", "glass", "oak_stairs", "short_grass"] {
            let mod = materials.material(BlockState(name: "mod:" + name, properties: [:]))
            XCTAssertEqual(mod.faces, Array(repeating: 0, count: 6), name)
            XCTAssertEqual(mod.tint, 0xffff_ffff, name)
            XCTAssertEqual(mod.kind, .opaque, name)
        }
        let vanilla = materials.material(BlockState(name: "minecraft:grass_block", properties: [:]))
        XCTAssertEqual(vanilla.faces, [1, 1, 3, 2, 1, 1])
        XCTAssertEqual(materials.material(BlockState(name: "minecraft:water", properties: [:])).kind, .translucent)
    }

    func testGuideSearchIncludesPropertiesAndDoesNotInventModWikiLinks() throws {
        let entry = ResourceGuide.Entry(id: "mod:beam", name: "Beam", kinds: ["block"], description: "", tags: [], properties: ["axis": ["x", "y", "z"]])
        let guide = ResourceGuide(entries: [entry])
        XCTAssertEqual(guide.search("axis z").map(\.id), [entry.id])
        XCTAssertNil(entry.wiki)
        XCTAssertEqual(try ResourceGuide.catalog.get().entry("oak_log")?.properties["axis"], ["x", "y", "z"])
    }

    func testGuideKeepsIndividualNotesSeparateFromGroupInformation() throws {
        let archive = try TestResources.archive([
            ("assets/minecraft/lang/en_us.json", Data(#"{"item.minecraft.unknown_test_item":"Unknown Test Item"}"#.utf8)),
            ("assets/minecraft/models/item/unknown_test_item.json", Data("{}".utf8)),
            ("assets/minecraft/blockstates/acacia_log.json", Data("{}".utf8)),
            ("assets/minecraft/blockstates/stone.json", Data("{}".utf8)),
            ("data/minecraft/tags/block/logs.json", Data(#"{"values":["minecraft:acacia_log"]}"#.utf8)),
        ])
        let guide = try ResourceGuide.load(archive)
        let log = try XCTUnwrap(guide.entry("acacia_log"))
        XCTAssertTrue(log.groupDescription?.contains("axis") == true)
        XCTAssertEqual(log.properties["axis"], ["x", "y", "z"])
        let unknown = try XCTUnwrap(guide.entry("unknown_test_item"))
        XCTAssertTrue(unknown.description.isEmpty)
        XCTAssertNil(unknown.groupDescription)
        XCTAssertTrue(guide.entries.contains { !$0.description.isEmpty })
    }

    func testGuideDoesNotTurnObsoleteNamesOrTooltipTranslationKeysIntoItems() throws {
        let archive = try TestResources.archive([
            (
                "assets/minecraft/lang/en_us.json",
                Data(
                    #"{"item.minecraft.clock":"Clock","item.minecraft.compass":"Compass","item.minecraft.scute":"Scute","item.modifiers.hand":"When in Hand","item.canUse.unknown":"Unknown"}"#
                        .utf8)
            ),
            ("assets/minecraft/models/item/clock.json", Data("{}".utf8)),
            ("assets/minecraft/items/compass.json", Data("{}".utf8)),
        ])
        let guide = try ResourceGuide.load(archive)
        XCTAssertTrue(guide.entry("clock")?.kinds.contains("item") == true)
        XCTAssertTrue(guide.entry("compass")?.kinds.contains("item") == true)
        for id in ["minecraft:scute", "modifiers:hand", "canUse:unknown"] { XCTAssertNil(guide.entry(id), id) }
    }

    func testEntityTranslationVariantsNeverBecomeCreatableCatalogEntries() throws {
        let archive = try TestResources.archive([
            (
                "assets/minecraft/lang/en_us.json",
                Data(
                    #"{"entity.minecraft.falling_block":"Falling Block","entity.minecraft.falling_block_type":"Falling %s","entity.minecraft.rabbit":"Rabbit","entity.minecraft.killer_bunny":"The Killer Bunny","entity.example.falling_block_type":"Custom Falling Block"}"#
                        .utf8)
            )
        ])
        let guide = try ResourceGuide.load(archive)
        for id in ["minecraft:falling_block_type", "minecraft:killer_bunny"] { XCTAssertNil(guide.entry(id), id) }
        for id in ["minecraft:falling_block", "minecraft:rabbit", "example:falling_block_type"] {
            XCTAssertTrue(guide.entry(id)?.kinds.contains("entity") == true, id)
        }
    }
}
