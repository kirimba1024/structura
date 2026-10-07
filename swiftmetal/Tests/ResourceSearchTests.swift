import XCTest
@testable import Structura

final class ResourceSearchTests: XCTestCase {
    private let guide = ResourceGuide(entries: [
        .init(id: "minecraft:oak_planks",name: "Oak Planks",kinds: ["block","item"],description: "Wood for building",tags: ["minecraft:planks"],properties: [:]),
        .init(id: "minecraft:oak_leaves",name: "Oak Leaves",kinds: ["block"],description: "Tree foliage",tags: ["minecraft:leaves"],properties: [:]),
        .init(id: "mod:oak_boat",name: "Oak Boat",kinds: ["entity"],description: "Wooden vehicle",tags: [],properties: [:]),
        .init(id: "mod:planks",name: "Decorative Material",kinds: ["block"],description: "Oak plank alternative",tags: [],properties: [:])
    ])

    func testNamesIdentifiersWordsAndTagsShareOneRankedSearch() {
        XCTAssertEqual(guide.search(" OAK_planks ").first?.id,"minecraft:oak_planks")
        XCTAssertEqual(guide.search("MINECRAFT:OAK_PLANKS").first?.id,"minecraft:oak_planks")
        XCTAssertEqual(guide.search("oak building").map(\.id),["minecraft:oak_planks"])
        XCTAssertEqual(guide.search("minecraft:leaves").map(\.id),["minecraft:oak_leaves"])
        XCTAssertEqual(guide.search("vehicle",kind: "entity").map(\.id),["mod:oak_boat"])
        XCTAssertTrue(guide.search("vehicle",kind: "block").isEmpty)
    }

    func testLimitsAndEmptyQueryKeepStableCatalogOrder() {
        XCTAssertEqual(guide.search("",limit: 20).map(\.id),guide.entries.map(\.id))
        XCTAssertEqual(guide.search("oak",kind: "block",limit: 1).count,1)
        XCTAssertTrue(guide.search("oak",limit: 0).isEmpty)
        XCTAssertTrue(guide.search("oak",limit: -1).isEmpty)
        XCTAssertEqual(guide.entry("oak_planks")?.id,"minecraft:oak_planks")
    }

    func testFallbackContainsBlocksOutsideTheFormerSixChoices() throws {
        let guide = try ResourceGuide.catalog.get()
        XCTAssertEqual(guide.search("oak log",kind: "block").first?.id,"minecraft:oak_log")
        XCTAssertTrue(try XCTUnwrap(guide.entry("oak_log")).properties["axis"]?.contains("x") == true)
        XCTAssertEqual(guide.search("magenta wool",kind: "block").first?.id,"minecraft:magenta_wool")
    }
}
