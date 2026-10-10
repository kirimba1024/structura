import XCTest
@testable import Structura

@MainActor final class ResourceBrowserWorkflowTests: XCTestCase {
    func testBrowsePagesSearchAndCategoriesStayWithinTheFieldsResourceKind() async {
        let entries = (0..<80).map { index in
            ResourceGuide.Entry(id: "example:block_\(index)",name: String(format: "Block %02d",index),kinds: ["block","item"],description: "Building material",tags: [index < 40 ? "minecraft:logs" : "minecraft:wool"],properties: [:])
        }+[
            .init(id: "minecraft:diamond",name: "Diamond",kinds: ["item"],description: "",tags: [],properties: [:]),
            .init(id: "minecraft:chest_minecart",name: "Chest Minecart",kinds: ["entity"],description: "Vehicle",tags: [],properties: [:])
        ]
        let guide = ResourceGuide(entries: entries)
        for kind in ["block","item","entity"] {
            let browser = ResourceBrowserSession(materials: nil,kind: kind,guide: guide)
            await browser.update()
            var seen = Set<String>()
            while let content = browser.content {
                XCTAssertTrue(browser.isCurrent)
                XCTAssertLessThanOrEqual(content.entries.count,36)
                XCTAssertTrue(content.entries.allSatisfy { $0.kinds.contains(kind) })
                seen.formUnion(content.entries.map(\.id))
                if browser.page+1 == content.count { break }
                browser.turnPage(1)
                XCTAssertFalse(browser.isCurrent)
                await browser.update()
            }
            XCTAssertEqual(seen,Set(entries.filter { $0.kinds.contains(kind) }.map(\.id)))
            browser.search = "Block 79"
            await browser.update()
            XCTAssertEqual(browser.page,0)
            XCTAssertEqual(browser.content?.entries.map(\.id),kind == "entity" ? [] : ["example:block_79"])
            browser.search = ""
            browser.category = "minecraft:logs"
            await browser.update()
            XCTAssertEqual(browser.content?.total,kind == "entity" ? 0 : 40)
            XCTAssertTrue(browser.content?.entries.allSatisfy { $0.tags.contains("minecraft:logs") } == true)
            browser.category = nil
            browser.search = "no-such-resource"
            await browser.update()
            XCTAssertEqual(browser.content?.total,0)
            XCTAssertTrue(browser.isCurrent)
        }
    }

    func testLoadedIconsAndRapidQueriesKeepOnlyTheLatestSearch() async throws {
        let materials = try TestResources.materials()
        let browser = ResourceBrowserSession(materials: materials,kind: "block")
        browser.search = "stone"
        let old = Task { await browser.update() }
        await Task.yield()
        browser.search = "birch log"
        await browser.update()
        await old.value
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.entries.first?.id,"minecraft:birch_log")
        XCTAssertNotNil(browser.images["minecraft:birch_log"])
        XCTAssertLessThanOrEqual(browser.images.count,36)
        browser.search = "no-such-resource"
        await browser.update()
        XCTAssertTrue(browser.images.isEmpty)
        XCTAssertTrue(browser.content?.entries.isEmpty == true)
    }
}
