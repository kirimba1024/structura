import TestSupport
import DataUI
import Voxel
import Meshing
import MapsCore
import Concurrency
import Assets
import Synchronization
@testable import Concurrency
import XCTest
@testable import Shell

@MainActor final class ResourceBrowserWorkflowTests: XCTestCase {
    func testTypingFindsMobsFromEveryPreviousCategoryAndExplicitFilteringCanBeCleared() async throws {
        let guide = ResourceGuide(entries: ["ghast","blaze","piglin","warden"].map {
            .init(id: "minecraft:"+$0,name: $0.capitalized,kinds: ["entity"],description: "",tags: [],properties: [:])
        }+[
            .init(id: "example:ghast",name: "Cloud Spirit",kinds: ["entity"],description: "",tags: [],properties: [:]),
            .init(id: "minecraft:redstone_block",name: "Block of Redstone",kinds: ["block","item"],description: "",tags: [],properties: [:])])
        let browser = ResourceBrowserSession(materials: nil,kind: nil,guide: guide,waitForSearch: {})
        for group in CreativeResourceGroup.allCases {
            for query in ["ghast","minecraft:ghast","blaze","piglin","warden","example:ghast","Cloud Spirit"] {
                browser.search = ""; browser.category = group.rawValue
                browser.search = query; await browser.update()
                XCTAssertNil(browser.category,"\(group): \(query)")
                let expected = query == "example:ghast" || query == "Cloud Spirit" ? "example:ghast" : "minecraft:"+query.replacingOccurrences(of: "minecraft:",with: "")
                XCTAssertEqual(browser.content?.entries.first?.id,expected)
            }
        }
        browser.search = "ghast"; browser.category = CreativeResourceGroup.redstone.rawValue
        await browser.update()
        XCTAssertEqual(browser.content?.total,0)
        browser.category = nil; await browser.update()
        XCTAssertEqual(browser.search,"ghast")
        XCTAssertEqual(Set(try XCTUnwrap(browser.content).entries.map(\.id)),["minecraft:ghast","example:ghast"])
        let picker = ResourceBrowserSession(materials: nil,kind: "block",guide: guide,waitForSearch: {},accepts: { $0.id == "minecraft:redstone_block" })
        picker.category = CreativeResourceGroup.building.rawValue; picker.search = "ghast"
        await picker.update(); XCTAssertEqual(picker.content?.total,0)
        picker.search = "redstone"; await picker.update()
        XCTAssertEqual(picker.content?.entries.map(\.id),["minecraft:redstone_block"])
    }

    func testBrowsingLoadsAndClicksDoNotUseTheTypingDelayButSearchChangesDo() async {
        let entries = (0..<80).map { index in
            ResourceGuide.Entry(id: "example:block_\(index)",name: String(format: "Block %02d",index),kinds: ["block"],description: "",tags: [],properties: [:])
        }
        let pauses = Mutex(0)
        let browser = ResourceBrowserSession(materials: nil,kind: "block",guide: ResourceGuide(entries: entries),
                                            waitForSearch: { pauses.withLock { $0 += 1 } })
        await browser.update()
        XCTAssertTrue(browser.isCurrent); XCTAssertEqual(pauses.withLock { $0 },0)
        browser.turnPage(1); await browser.update()
        XCTAssertEqual(browser.content?.index,1); XCTAssertEqual(pauses.withLock { $0 },0)
        browser.category = CreativeResourceGroup.other.rawValue; await browser.update()
        XCTAssertEqual(browser.content?.index,0); XCTAssertEqual(pauses.withLock { $0 },0)
        browser.search = "Block 79"; await browser.update()
        XCTAssertEqual(browser.content?.entries.map(\.id),["example:block_79"])
        XCTAssertEqual(pauses.withLock { $0 },1)
        browser.category = nil; await browser.update()
        XCTAssertEqual(pauses.withLock { $0 },1)
        browser.search = "Block 78"; await browser.update()
        XCTAssertEqual(pauses.withLock { $0 },2)
        XCTAssertEqual(browser.content?.entries.map(\.id),["example:block_78"])
    }

    func testCancellingOneSearchStopsItsLoadingStateAndAllowsRetry() async {
        let guide = ResourceGuide(entries: [.init(id: "minecraft:stone",name: "Stone",kinds: ["block"],description: "",tags: [],properties: [:])])
        let browser = ResourceBrowserSession(materials: nil,kind: "block",guide: guide)
        let started = expectation(description: "Resource search started")
        let task = Task { started.fulfill(); await browser.update() }
        await fulfillment(of: [started],timeout: 5)
        task.cancel()
        await task.value
        XCTAssertFalse(browser.loading)
        XCTAssertTrue(browser.error.isEmpty)
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.entries.map(\.id),["minecraft:stone"])
    }

    func testCancelledEarlierSearchDoesNotClearANewerSearchWithTheSameQuery() async throws {
        let worker = WorkPool(name: "Held resource browser",count: 1),release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let occupied = expectation(description: "Resource worker held")
        let holding = Task { try await worker.run { occupied.fulfill(); release.wait() } }
        await fulfillment(of: [occupied],timeout: 5)
        let guide = ResourceGuide(entries: [.init(id: "minecraft:stone",name: "Stone",kinds: ["block"],description: "",tags: [],properties: [:])])
        let browser = ResourceBrowserSession(materials: nil,kind: "block",guide: guide,worker: worker)
        let oldStarted = expectation(description: "Old search started"),newStarted = expectation(description: "New search started")
        let old = Task { oldStarted.fulfill(); await browser.update() }
        await fulfillment(of: [oldStarted],timeout: 5)
        let latest = Task { newStarted.fulfill(); await browser.update() }
        await fulfillment(of: [newStarted],timeout: 5)
        old.cancel()
        await old.value
        XCTAssertTrue(browser.loading)
        release.signal()
        try await holding.value
        await latest.value
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.entries.map(\.id),["minecraft:stone"])
    }

    func testCreativeTabsCoverEveryBlockAndKeepTechnicalAirOutOfTheOrdinaryPalette() throws {
        let guide = try ResourceGuide.catalog.get()
        let blocks = guide.entries.filter { $0.kinds.contains("block") }
        XCTAssertGreaterThan(blocks.count,1000)
        var covered = Set<String>()
        for group in CreativeResourceGroup.allCases {
            let page = ResourceCatalogPage(guide: guide,kind: "block",request: .init(search: "",category: group.rawValue,page: 0))
            XCTAssertTrue(page.entries.allSatisfy { CreativeResourceGroup.groups($0).contains(group) })
            covered.formUnion(blocks.filter { CreativeResourceGroup.groups($0).contains(group) }.map(\.id))
        }
        XCTAssertEqual(covered,Set(blocks.map(\.id)))
        let ordinary = ResourceCatalogPage(guide: guide,kind: "block",request: .init(search: "",category: nil,page: 0))
        XCTAssertTrue(ordinary.categories.allSatisfy { CreativeResourceGroup(rawValue: $0.id) != nil })
        XCTAssertEqual(ordinary.total,blocks.filter { !CreativeResourceGroup.groups($0).contains(.technical) }.count)
        for id in ["minecraft:air","minecraft:cave_air","minecraft:void_air"] {
            let air = try XCTUnwrap(guide.entry(id))
            XCTAssertEqual(CreativeResourceGroup.groups(air),[.technical])
            XCTAssertFalse(air.name.isEmpty)
            let found = ResourceCatalogPage(guide: guide,kind: "block",request: .init(search: id,category: nil,page: 0))
            XCTAssertTrue(found.entries.contains { $0.id == id })
        }
        XCTAssertTrue(CreativeResourceGroup.groups(try XCTUnwrap(guide.entry("minecraft:cactus"))).contains(.natural))
        XCTAssertFalse(CreativeResourceGroup.groups(try XCTUnwrap(guide.entry("minecraft:red_sand"))).contains(.colored))
        XCTAssertTrue(CreativeResourceGroup.groups(try XCTUnwrap(guide.entry("minecraft:white_bed"))).isSuperset(of: [.colored,.functional]))
    }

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
            browser.category = CreativeResourceGroup.other.rawValue
            await browser.update()
            XCTAssertEqual(browser.content?.total,entries.filter { $0.kinds.contains(kind) && CreativeResourceGroup.groups($0).contains(.other) }.count)
            XCTAssertTrue(browser.content?.entries.allSatisfy { CreativeResourceGroup.groups($0).contains(.other) } == true)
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
