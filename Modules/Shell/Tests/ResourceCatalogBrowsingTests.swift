import Assets
import DataUI
import Synchronization
import TestSupport
import XCTest

@MainActor final class ResourceCatalogBrowsingTests: XCTestCase {
    func testBrowsingReusesItsFilterAndCategoryIconsWhileKeepingOnlyOnePageOfImages() async throws {
        let materials = try TestResources.java1211Materials()
        let filters = Mutex(0)
        let browser = ResourceBrowserSession(
            materials: materials, kind: "block", waitForSearch: {},
            accepts: { _ in
                filters.withLock { $0 += 1 }
                return true
            })
        browser.resizePage(to: 56)
        var timings: [String: Double] = [:]
        func update(_ name: String) async {
            let started = Date.timeIntervalSinceReferenceDate
            await browser.update()
            timings[name] = (Date.timeIntervalSinceReferenceDate - started) * 1000
        }
        await update("open_ms")
        let count = filters.withLock { $0 }
        let icons = browser.groupImages
        XCTAssertFalse(icons.isEmpty)
        browser.turnPage(1)
        await update("next_page_ms")
        XCTAssertEqual(browser.content?.index, 1)
        browser.category = "minecraft:functional_blocks"
        await update("category_ms")
        browser.search = "minecraft:oak_wall_sign"
        await update("search_ms")
        XCTAssertEqual(browser.content?.choices.first?.identifier, "minecraft:oak_wall_sign")
        browser.category = "minecraft:functional_blocks"
        await update("filtered_search_ms")
        XCTAssertEqual(browser.content?.choices.first?.identifier, "minecraft:oak_wall_sign")
        XCTAssertEqual(filters.withLock { $0 }, count)
        XCTAssertEqual(count, materials.guide?.entries.filter { $0.kinds.contains("block") }.count)
        for (id, icon) in icons { XCTAssertTrue(browser.groupImages[id] === icon, id) }
        XCTAssertEqual(Set(browser.images.keys), Set(try XCTUnwrap(browser.content).choices.map(\.identifier)))
        XCTAssertLessThanOrEqual(browser.images.count, browser.pageSize)
        browser.search = "no such resource"
        await browser.update()
        XCTAssertTrue(browser.images.isEmpty)
        XCTAssertTrue(browser.isCurrent)
        print("Resource catalog browsing milliseconds: \(timings)")
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try JSONSerialization.data(withJSONObject: timings, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("catalog-browsing.json"))
        }
    }

    func testPreparingOncePreservesEveryPageAndReportsTheCostOfRepeatedPreparation() throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let profile = try XCTUnwrap(materials.creativeCatalog)
        let started = Date.timeIntervalSinceReferenceDate
        let catalog = ResourceCatalogIndex(guide: guide, kind: "block", catalog: profile)
        let results = catalog.search("", category: nil)
        let first = ResourceCatalogPage(catalog: catalog, results: results, page: 0)
        let prepared = (0..<first.count).map { ResourceCatalogPage(catalog: catalog, results: results, page: $0).choices.map(\.id) }
        let preparedMS = (Date.timeIntervalSinceReferenceDate - started) * 1000
        let repeatedStart = Date.timeIntervalSinceReferenceDate
        let repeated = (0..<first.count).map {
            ResourceCatalogPage(guide: guide, kind: "block", request: .init(search: "", category: nil, page: $0), catalog: profile).choices.map(\.id)
        }
        let repeatedMS = (Date.timeIntervalSinceReferenceDate - repeatedStart) * 1000
        XCTAssertEqual(prepared, repeated)
        XCTAssertEqual(Set(prepared.flatMap { $0 }).count, results.entries.count)
        print("Resource catalog \(first.count) pages: prepared \(preparedMS) ms; repeated preparation \(repeatedMS) ms")
    }

    func testCreativeContextUsesAnAvailableKindAndDoesNotTurnAnOfflineBlockIntoAnItem() {
        let guide = ResourceGuide(entries: [
            .init(id: "minecraft:stone", name: "Stone", kinds: ["block"], description: "", tags: [], properties: [:])
        ])
        let page = ResourceCatalogPage(guide: guide, kind: nil, request: .init(search: "", category: "minecraft:building_blocks", page: 0))
        XCTAssertEqual(page.choices.first?.kind, "block")
    }

    func testViewportResizingPreservesTheVisibleAnchorAndDoesNotRebuildTheFilter() async throws {
        let entries = (0..<600).map {
            ResourceGuide.Entry(id: "example:block_\($0)", name: String(format: "Block %03d", $0), kinds: ["block"], description: "", tags: [], properties: [:])
        }
        let filters = Mutex(0)
        let browser = ResourceBrowserSession(
            materials: nil, kind: "block", guide: ResourceGuide(entries: entries), waitForSearch: {},
            accepts: { _ in
                filters.withLock { $0 += 1 }
                return true
            })
        await browser.update()
        browser.turnPage(3)
        await browser.update()
        let anchor = try XCTUnwrap(browser.content?.choices.first?.identifier)
        browser.resizePage(to: 56)
        XCTAssertFalse(browser.isCurrent)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.count, 56)
        XCTAssertTrue(browser.content?.choices.contains { $0.identifier == anchor } == true)
        XCTAssertEqual(browser.content?.count, 11)
        XCTAssertEqual(filters.withLock { $0 }, 600)
        browser.resizePage(to: Int.max)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.count, ResourceCatalogPage.maximumSize)
        browser.resizePage(to: 0)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.count, 1)
        XCTAssertEqual(filters.withLock { $0 }, 600)
    }
}
