import Assets
import DataUI
import Meshing
import Voxel
import XCTest

@testable import Shell

final class ResourceSearchTests: XCTestCase {
    func testEnterWaitsForTheCurrentQueryAndRejectsStaleSuggestions() {
        var suggestions = ResourceSuggestions()
        let oak = guide.search("oak planks")
        let leaves = guide.search("leaves")
        XCTAssertNil(suggestions.receive(oak, for: "oak", current: "oak"))
        XCTAssertNil(suggestions.submit("leaves"))
        XCTAssertTrue(suggestions.matching("leaves").isEmpty)
        XCTAssertNil(suggestions.receive(oak, for: "oak", current: "leaves"))
        XCTAssertEqual(suggestions.receive(leaves, for: "leaves", current: "leaves")?.id, "minecraft:oak_leaves")
        XCTAssertEqual(suggestions.submit("leaves")?.id, "minecraft:oak_leaves")
        XCTAssertNil(suggestions.submit("unknown"))
        XCTAssertNil(suggestions.receive([], for: "unknown", current: "unknown"))
    }

    private let guide = ResourceGuide(entries: [
        .init(
            id: "minecraft:oak_planks", name: "Oak Planks", kinds: ["block", "item"], description: "Wood for building", tags: ["minecraft:planks"],
            properties: [:]),
        .init(id: "minecraft:oak_leaves", name: "Oak Leaves", kinds: ["block"], description: "Tree foliage", tags: ["minecraft:leaves"], properties: [:]),
        .init(id: "mod:oak_boat", name: "Oak Boat", kinds: ["entity"], description: "Wooden vehicle", tags: [], properties: [:]),
        .init(id: "mod:planks", name: "Decorative Material", kinds: ["block"], description: "Oak plank alternative", tags: [], properties: [:]),
    ])

    func testNamesIdentifiersWordsAndTagsShareOneRankedSearch() {
        XCTAssertEqual(guide.search(" OAK_planks ").first?.id, "minecraft:oak_planks")
        XCTAssertEqual(guide.search("MINECRAFT:OAK_PLANKS").first?.id, "minecraft:oak_planks")
        XCTAssertEqual(guide.search("oak building").map(\.id), ["minecraft:oak_planks"])
        XCTAssertEqual(guide.search("minecraft:leaves").map(\.id), ["minecraft:oak_leaves"])
        XCTAssertEqual(guide.search("vehicle", kind: "entity").map(\.id), ["mod:oak_boat"])
        XCTAssertTrue(guide.search("vehicle", kind: "block").isEmpty)
    }

    func testLimitsAndEmptyQueryKeepStableCatalogOrder() {
        XCTAssertEqual(guide.search("", limit: 20).map(\.id), guide.entries.map(\.id))
        XCTAssertEqual(guide.search("oak", kind: "block", limit: 1).count, 1)
        XCTAssertTrue(guide.search("oak", limit: 0).isEmpty)
        XCTAssertTrue(guide.search("oak", limit: -1).isEmpty)
        XCTAssertEqual(guide.entry("oak_planks")?.id, "minecraft:oak_planks")
    }

    func testTagQueriesFilterMembershipAndCombineWithNamesWithoutMatchingWikiMentions() {
        XCTAssertEqual(guide.search("#planks oak").map(\.id), ["minecraft:oak_planks"])
        XCTAssertEqual(guide.search("#minecraft:leaves").map(\.id), ["minecraft:oak_leaves"])
        XCTAssertTrue(guide.search("#oak").isEmpty)
        XCTAssertTrue(guide.search("#").isEmpty)
        XCTAssertTrue(guide.search("#leaves #planks").isEmpty)
        XCTAssertEqual(guide.search("#LEAVES tree").map(\.id), ["minecraft:oak_leaves"])
    }

    func testPropertiesAliasesAndWikiFactsUseTheSameIndexWithExactNamesFirst() {
        let guide = ResourceGuide(entries: [
            .init(
                id: "minecraft:oak_stairs", name: "Oak Stairs", kinds: ["block"], description: "", tags: ["minecraft:wooden_stairs"],
                properties: ["waterlogged": ["false", "true"]], facts: [.init(title: "Use", text: "Construction and decoration")], aliases: ["Wooden steps"]),
            .init(id: "minecraft:construction", name: "Construction", kinds: ["block"], description: "", tags: [], properties: [:]),
        ])
        XCTAssertEqual(guide.search("wooden steps").map(\.id), ["minecraft:oak_stairs"])
        XCTAssertEqual(guide.search("waterlogged=true #wooden_stairs").map(\.id), ["minecraft:oak_stairs"])
        XCTAssertEqual(guide.search("construction").map(\.id), ["minecraft:construction", "minecraft:oak_stairs"])
        XCTAssertTrue(guide.search("waterlogged=missing").isEmpty)
    }

    func testFallbackContainsBlocksOutsideTheFormerSixChoices() throws {
        let guide = try ResourceGuide.catalog.get()
        XCTAssertEqual(guide.search("oak log", kind: "block").first?.id, "minecraft:oak_log")
        XCTAssertTrue(try XCTUnwrap(guide.entry("oak_log")).properties["axis"]?.contains("x") == true)
        XCTAssertEqual(guide.search("magenta wool", kind: "block").first?.id, "minecraft:magenta_wool")
    }
}
