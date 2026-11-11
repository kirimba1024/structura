import Formats
import TestSupport
import XCTest

@testable import Assets

final class NativeCreativeCatalogTests: XCTestCase {
    func testNative1211OrderMembershipIconsAndOperatorItems() throws {
        let value = try XCTUnwrap(CreativeCatalog.bundled(version: "1.21.1"))
        try value.validate()
        XCTAssertEqual(value.tabs.count, 11)
        XCTAssertEqual(
            value.tabs.map(\.id),
            [
                "building_blocks", "colored_blocks", "natural_blocks", "functional_blocks", "redstone_blocks", "tools_and_utilities", "combat",
                "food_and_drinks", "ingredients", "spawn_eggs", "op_blocks",
            ].map { "minecraft:" + $0 })
        let building = try XCTUnwrap(value.tabs.first)
        XCTAssertEqual(
            Array(building.entries.prefix(5)), ["oak_log", "oak_wood", "stripped_oak_log", "stripped_oak_wood", "oak_planks"].map { "minecraft:" + $0 })
        XCTAssertEqual(value.tabs[3].icon, "minecraft:oak_sign")
        XCTAssertEqual(value.tabs[4].icon, "minecraft:redstone")
        XCTAssertEqual(value.tabs[5].icon, "minecraft:diamond_pickaxe")
        XCTAssertTrue(value.tabs[9].entries.contains("minecraft:spawner"))
        XCTAssertTrue(value.tabs[9].entries.contains("minecraft:trial_spawner"))
        XCTAssertEqual(value.tabs[10].name, "Operator Utilities")
        XCTAssertTrue(value.tabs[10].entries.contains("minecraft:jigsaw"))
        XCTAssertEqual(value.tabs.filter { $0.entries.contains("minecraft:oak_log") }.map(\.id), ["minecraft:building_blocks", "minecraft:natural_blocks"])
        XCTAssertEqual(Array(try XCTUnwrap(value.itemTints["minecraft:pig_spawn_egg"]).prefix(2)), [15_771_042, 14_377_823])
        XCTAssertEqual(value.itemTints["minecraft:potion"]?.first, 3_694_022)
        XCTAssertEqual(value.itemTints["minecraft:grass_block"]?.first, 8_174_955)
        XCTAssertEqual(value.blockItems?["minecraft:oak_wall_sign"], "minecraft:oak_sign")
        let modern = try XCTUnwrap(CreativeCatalog.bundled(version: "26.3"))
        try modern.validate()
        XCTAssertEqual(modern.tabs.count, 11)
        XCTAssertTrue(modern.tabs[0].entries.contains("minecraft:pale_oak_log"))
        XCTAssertFalse(value.tabs[0].entries.contains("minecraft:pale_oak_log"))
    }

    func testNamespacedProfilePreservesCustomTabsMembershipAndOrder() throws {
        let raw =
            #"{"version":"1.21.1","tabs":[{"id":"workshop:stones","name":"Workshop Stonework","icon":"workshop:stone","entries":["workshop:cut_stone","minecraft:stone","workshop:stone"]},{"id":"workshop:machines","name":"Workshop Machines","icon":"workshop:gear","entries":["workshop:gear","workshop:stone"]}],"search":["workshop:cut_stone","minecraft:stone","workshop:gear","workshop:stone"],"itemTints":{"workshop:gear":[15658734]}}"#
        let archive = try TestResources.archive([("structura/creative_catalog.json", Data(raw.utf8))])
        let value = try XCTUnwrap(CreativeCatalog.load(archive, version: "1.21.1"))
        XCTAssertEqual(value.tabs.map(\.name), ["Workshop Stonework", "Workshop Machines"])
        XCTAssertEqual(value.tabs[0].entries, ["workshop:cut_stone", "minecraft:stone", "workshop:stone"])
        XCTAssertEqual(value.tabs.filter { $0.entries.contains("workshop:stone") }.count, 2)
        XCTAssertEqual(value.itemTints["workshop:gear"], [15_658_734])
        XCTAssertThrowsError(try CreativeCatalog.load(archive, version: "26.3"))
    }

    func testUnknownClientDoesNotInheritAnUnrelatedCreativeProfileAndInvalidCatalogIsRejected() throws {
        XCTAssertNil(try CreativeCatalog.bundled(version: "unsupported"))
        let duplicate = CreativeCatalog(
            version: "fixture", tabs: [.init(id: "mod:tab", name: "Tab", icon: "mod:item", entries: ["mod:item", "mod:item"])], search: ["mod:item"])
        XCTAssertThrowsError(try duplicate.validate())
        let search = CreativeCatalog(version: "fixture", tabs: [], search: ["mod:item", "mod:item"])
        XCTAssertThrowsError(try search.validate())
    }
}
