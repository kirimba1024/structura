import Assets
import Concurrency
import DataEditing
import DataUI
import Document
import Formats
import Meshing
import PixelUI
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class NBTSectionTests: XCTestCase {
    func testLateSectionFailureAndCancellationCannotReplaceNewerMetadata() async throws {
        for cancelled in [false, true] {
            let sections = NBTSectionSession()
            let roots = NBTRootSession()
            let slow = WorkPool(name: "Held section metadata", count: 1)
            let fast = WorkPool(name: "Current section metadata", count: 1)
            await sections.refresh("{id:'minecraft:stone'}", entities: false, worker: fast, roots: roots)
            XCTAssertTrue(sections.sections.isEmpty)
            let gate = DispatchSemaphore(value: 0)
            let began = expectation(description: "Section worker held")
            defer { gate.signal() }
            let holding = Task {
                try await slow.run {
                    began.fulfill()
                    gate.wait()
                }
            }
            await fulfillment(of: [began], timeout: 5)
            let queued = expectation(description: "Older metadata request queued")
            let older = Task {
                queued.fulfill()
                await sections.refresh("{not-valid", entities: false, worker: slow, roots: roots)
            }
            await fulfillment(of: [queued], timeout: 5)
            await sections.refresh("{id:'minecraft:cow',CustomName:'Current'}", entities: false, worker: fast, roots: roots)
            let current = sections.sections
            XCTAssertEqual(current.map(\.kind), [.text])
            if cancelled { older.cancel() }
            gate.signal()
            try await holding.value
            await older.value
            XCTAssertEqual(sections.sections, current)
        }
    }

    func testSectionIdentitySurvivesChangedFieldsAndAnAdditionalEntity() throws {
        let original = try NBTSections.read(SNBT.decode(#"{Entities:[{id:"minecraft:villager",Offers:{Recipes:[]}}]}"#), entities: true)
        let expanded = try NBTSections.read(
            SNBT.decode(#"{Entities:[{id:"minecraft:villager",Offers:{Recipes:[]},VillagerData:{level:1}}, {id:"minecraft:villager",Offers:{Recipes:[]}}]}"#),
            entities: true)
        let first = try XCTUnwrap(original.first { $0.kind == .trades })
        let updated = try XCTUnwrap(expanded.first { $0.kind == .trades && $0.entityIndex == 0 })
        let second = try XCTUnwrap(expanded.first { $0.kind == .trades && $0.entityIndex == 1 })
        XCTAssertEqual(first.id, updated.id)
        XCTAssertNotEqual(first.title, updated.title)
        XCTAssertNotEqual(updated.id, second.id)
        XCTAssertEqual(updated.paths, [[.key("Entities"), .index(0), .key("Offers")], [.key("Entities"), .index(0), .key("VillagerData")]])
        XCTAssertEqual(second.paths, [[.key("Entities"), .index(1), .key("Offers")]])
        XCTAssertEqual(updated.title, "Trades · #1")
    }

    func testLegacyItemAppearanceAndTextHaveSeparateEditablePaths() async throws {
        let source =
            #"{id:"minecraft:item",Item:{id:"minecraft:leather_helmet",Count:1b,tag:{display:{Name:"Helmet",Lore:["Keep me"],color:11259375},Custom:99L}}}"#
        let root = try SNBT.decode(source)
        let sections = try NBTSections.read(root, entities: false)
        let path: [NBTPath.Component] = [.key("Item"), .key("tag"), .key("display")]
        let appearance = try XCTUnwrap(sections.first { $0.title == "Appearance" })
        XCTAssertEqual(appearance.paths, [path + [.key("color")]])
        XCTAssertEqual(sections.first { $0.title == "Text & books" }?.paths, [path + [.key("Name")], path + [.key("Lore")]])
        let fields = NBTFieldSession(worker: WorkPool(name: "Legacy item fields", count: 1))
        await fields.refresh(source, expanded: [], search: "", paths: appearance.paths)
        XCTAssertEqual(fields.rows.map(\.label), ["color"])
        let updated = try await fields.replacing(source, at: appearance.paths[0], with: "45", player: false)
        XCTAssertEqual(try SNBT.decode(updated), try NBTPath(components: appearance.paths[0]).replacing(in: root, with: .int(45)))
        XCTAssertEqual(try NBTSections.read(SNBT.decode(#"{id:"minecraft:mannequin",pose:"standing"}"#), entities: false).map(\.title), ["Pose"])
    }

    func testEntitySectionsUseStoredLegacyAndModernPathsWithoutChangingTheSchema() async throws {
        for equipment in ["ArmorItems:[{id:\"minecraft:diamond_helmet\",Count:1b}]", "equipment:{head:{id:\"minecraft:diamond_helmet\",count:1}}"] {
            let source =
                "{Entities:[{id:\"minecraft:villager\",\(equipment),Offers:{Recipes:[{buy:{id:\"minecraft:emerald\",count:3},sell:{id:\"minecraft:stone\",count:1},maxUses:12}]},CustomNumber:99L}]}"
            let root = try SNBT.decode(source)
            let sections = try NBTSections.read(root, entities: true)
            XCTAssertTrue(sections.contains { $0.title == "Equipment" })
            let trades = try XCTUnwrap(sections.first { $0.title == "Trades" })
            let paths: [[NBTPath.Component]] = [[.key("Entities"), .index(0), .key("Offers")]]
            XCTAssertEqual(trades.paths, paths)
            let fields = NBTFieldSession(worker: WorkPool(name: "NBT sections fixture", count: 1))
            let recipe: [NBTPath.Component] = paths[0] + [.key("Recipes"), .index(0)]
            await fields.refresh(source, expanded: Set(paths + [paths[0] + [.key("Recipes")], recipe]), search: "", paths: paths)
            XCTAssertTrue(fields.rows.contains { $0.label == "maxUses" })
            XCTAssertFalse(fields.rows.contains { $0.label == "CustomNumber" || $0.label == "equipment" || $0.label == "ArmorItems" })
            let updated = try await fields.replacing(source, at: recipe + [.key("maxUses")], with: "24", player: false)
            let expected = try NBTPath(components: recipe + [.key("maxUses")]).replacing(in: root, with: .int(24))
            XCTAssertEqual(try SNBT.decode(updated), expected)
        }
    }

    func testItemBookSignAndSpawnerSectionsKeepNestedOwnersAndUnknownFields() throws {
        let source =
            #"{id:"minecraft:item",Item:{id:"minecraft:written_book",count:1,components:{"minecraft:written_book_content":{author:"Alex",pages:[{raw:"Hello"}]},"minecraft:enchantments":{levels:{"minecraft:unbreaking":3}},"mod:custom":{Number:99L}}}}"#
        let sections = try NBTSections.read(SNBT.decode(source), entities: false)
        XCTAssertEqual(sections.first { $0.title == "Item components" }?.paths, [[.key("Item"), .key("components")]])
        XCTAssertEqual(sections.first { $0.title == "Text & books" }?.paths, [[.key("Item"), .key("components"), .key("minecraft:written_book_content")]])
        XCTAssertTrue(sections.contains { $0.title == "Enchantments" })
        XCTAssertFalse(sections.contains { $0.title == "Display" })
        let sign = try SNBT.decode(#"{id:"minecraft:sign",front_text:{messages:["Hello"]},back_text:{messages:["World"]},is_waxed:1b}"#)
        XCTAssertEqual(try NBTSections.read(sign, entities: false).first { $0.title == "Text & books" }?.paths.count, 3)
        let spawner = try SNBT.decode(#"{id:"minecraft:mob_spawner",SpawnData:{entity:{id:"minecraft:sheep"}},Delay:20s}"#)
        XCTAssertEqual(try NBTSections.read(spawner, entities: false).first { $0.title == "Spawner" }?.paths.count, 2)
        let sheep = try NBTSections.read(SNBT.decode(#"{id:"minecraft:sheep",Color:14b}"#), entities: false)
        XCTAssertEqual(sheep.map(\.title), ["Appearance"])
    }

    func testSectionSearchDoesNotSpendItsLimitOnFieldsOutsideTheSection() throws {
        let outside = (0..<300).map { NBT.compound(["amount": .int(Int32($0))]) }
        let root: NBT = .compound(["AOutside": .list(type: 10, outside), "equipment": .compound(["head": .compound(["amount": .int(7)])])])
        let matches = try NBTOutline.matches(root, text: "amount", paths: [[.key("equipment")]], check: {})
        XCTAssertEqual(matches.map(\.path), [[.key("equipment"), .key("head"), .key("amount")]])
    }

    func testTechnicalEntitiesAreDiscoverableAlongsideVehiclesProjectilesAndDecorations() throws {
        let guide = try ResourceGuide.load(ZipArchive(url: LaunchOptions([]).assetURL()))
        for id in ["block_display", "item_display", "text_display", "interaction", "marker", "experience_orb"] {
            XCTAssertTrue(try XCTUnwrap(guide.entry("minecraft:" + id), id).kinds.contains("entity"))
        }
        for (id, group) in [
            ("minecraft:sheep", IndividualEntityGroup.creatures), ("minecraft:chest_minecart", .vehicles), ("minecraft:oak_boat", .vehicles),
            ("minecraft:glow_item_frame", .decorations), ("minecraft:trident", .projectiles), ("minecraft:text_display", .displays),
            ("minecraft:interaction", .technical), ("minecraft:experience_orb", .technical), ("mod:unknown", .other),
        ] {
            XCTAssertTrue(group.matches(id), id)
            XCTAssertTrue(IndividualEntityGroup.all.matches(id))
        }
    }
}
