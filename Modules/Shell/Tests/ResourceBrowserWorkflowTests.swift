import Analysis
import Assets
import Concurrency
import DataUI
import MapsCore
import Meshing
import Minecraft
import Synchronization
import TestSupport
import Voxel
import XCTest

@testable import Concurrency
@testable import Shell

@MainActor final class ResourceBrowserWorkflowTests: XCTestCase {
    func testCancellingARefreshCannotReactivateThePreviousCards() async throws {
        let worker = WorkPool(name: "Resource refresh cancellation", count: 1)
        let browser = ResourceBrowserSession(materials: nil, kind: "player", worker: worker)
        browser.profiles = [CatalogProfile(id: "saved-player", name: "Saved player")]
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        let previous = browser.content?.choices.map(\.id)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let occupied = expectation(description: "Refresh worker held")
        let holding = Task {
            try await worker.run {
                occupied.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 5)
        let started = expectation(description: "Refresh started")
        let refreshing = Task {
            started.fulfill()
            await browser.update()
        }
        await fulfillment(of: [started], timeout: 5)
        refreshing.cancel()
        await refreshing.value
        XCTAssertFalse(browser.loading)
        XCTAssertFalse(browser.isCurrent)
        XCTAssertNil(browser.shownRequest)
        XCTAssertTrue(browser.error.isEmpty)
        XCTAssertEqual(browser.content?.choices.map(\.id), previous)
        release.signal()
        try await holding.value
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.choices.map(\.id), previous)
    }

    func testOpeningTheCatalogCancelsPendingAutocompleteWithoutDiscardingItsResults() {
        let entry = ResourceGuide.Entry(id: "minecraft:stone", name: "Stone", kinds: ["block"], description: "", tags: [], properties: [:])
        var suggestions = ResourceSuggestions()
        XCTAssertNil(suggestions.submit("stone"))
        suggestions.cancelSubmission()
        XCTAssertNil(suggestions.receive([entry], for: "stone", current: "stone"))
        XCTAssertEqual(suggestions.matching("stone").map(\.id), [entry.id])
        XCTAssertEqual(suggestions.submit("stone")?.id, entry.id)
    }

    func testCatalogResizeKeepsItsHistoryAnchorAndRestoresUsingTheCurrentPageSize() async {
        let browser = ResourceBrowserSession(materials: nil, kind: "player")
        browser.profiles = (0..<100).map { CatalogProfile(id: "player-\($0)", name: "Player \($0)") }
        await browser.update()
        browser.turnPage(1)
        await browser.update()
        XCTAssertEqual(browser.page, 1)
        let first = browser.content?.choices.first?.identifier
        let navigation = browser.navigation
        browser.resizePage(to: 18)
        await browser.update()
        XCTAssertEqual(browser.page, 2)
        XCTAssertEqual(browser.navigation, navigation)
        XCTAssertEqual(browser.content?.choices.first?.identifier, first)
        browser.resizePage(to: 40)
        browser.restoreNavigation(navigation)
        await browser.update()
        XCTAssertEqual(browser.page, 0)
        XCTAssertEqual(browser.navigation, navigation)
        XCTAssertEqual(browser.content?.choices.first?.identifier, first)
        browser.turnPage(1)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.first?.identifier, "player-76")
        browser.turnPage(-1)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.first?.identifier, first)
    }

    func testBlockPickerSearchesOneCompleteCatalogInNativeOrder() throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let catalog = try XCTUnwrap(materials.creativeCatalog)
        let all = ResourceCatalogPage(guide: guide, kind: "block", request: .init(search: "", page: 0), catalog: catalog)
        XCTAssertEqual(all.total, guide.entries.filter { $0.kinds.contains("block") }.count)
        XCTAssertEqual(all.choices.first?.identifier, "minecraft:oak_log")
        for query in ["dirt", "portal", "frame", "#leaves"] {
            let page = ResourceCatalogPage(guide: guide, kind: "block", request: .init(search: query, page: 0), catalog: catalog)
            XCTAssertGreaterThan(page.total, 0, query)
            XCTAssertTrue(page.choices.allSatisfy { $0.kind == "block" })
        }
    }

    func testRegistryContextSeparatesTheWitherMobFromStatusEffects() throws {
        let guide = try XCTUnwrap(TestResources.java1211Materials().guide)
        let entities = ResourceCatalogPage(guide: guide, kind: "entity", request: .init(search: "", page: 0))
        XCTAssertEqual(entities.total, guide.entries.filter { $0.kinds.contains("entity") }.count)
        let mob = ResourceCatalogPage(guide: guide, kind: "entity", request: .init(search: "minecraft:wither", page: 0))
        let effect = ResourceCatalogPage(guide: guide, kind: "effect", request: .init(search: "minecraft:wither", page: 0))
        XCTAssertEqual(mob.choices.first?.identifier, effect.choices.first?.identifier)
        XCTAssertEqual(mob.choices.first?.kind, "entity")
        XCTAssertEqual(effect.choices.first?.kind, "effect")
        XCTAssertNotEqual(mob.choices.first?.id, effect.choices.first?.id)
        let statuses = ResourceCatalogPage(guide: guide, kind: "effect", request: .init(search: "", page: 0))
        XCTAssertEqual(statuses.total, guide.entries.filter { $0.kinds.contains("effect") }.count)
        XCTAssertTrue(statuses.choices.allSatisfy { $0.kind == "effect" })
    }

    func testSavedPlayersUseTheSharedPagesAndSearchWithoutNormalizingTheirUUIDs() async throws {
        let browser = ResourceBrowserSession(materials: nil, kind: "player", waitForSearch: {})
        browser.profiles = (0..<75).map { CatalogProfile(id: String(format: "ABC-%02d", $0), name: String(format: "Player %02d", $0)) }
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.total, 75)
        XCTAssertEqual(browser.content?.choices.count, 36)
        XCTAssertTrue(browser.images.isEmpty)
        XCTAssertEqual(browser.content?.choices.first?.identifier, "ABC-00")
        browser.turnPage(2)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.count, 3)
        browser.search = "player 74"
        await browser.update()
        XCTAssertEqual(browser.content?.choices.map(\.identifier), ["ABC-74"])
        XCTAssertEqual(browser.content?.choices.first?.id, "player|ABC-74")
        let request = browser.request
        browser.profiles = [CatalogProfile(id: "raw-UUID", name: "Player 74")]
        XCTAssertNotEqual(browser.request, request)
        XCTAssertFalse(browser.isCurrent)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.map(\.identifier), ["raw-UUID"])
        browser.profiles = []
        await browser.update()
        XCTAssertEqual(browser.content?.total, 0)
        XCTAssertTrue(browser.isCurrent)
    }

    func testDisplayTypesUseExplicitSymbolsInsteadOfAnInventedStoneInstance() async throws {
        let materials = try TestResources.materials()
        for id in ["minecraft:block_display", "minecraft:item_display", "minecraft:text_display"] {
            let symbol = try XCTUnwrap(ResourcePreview.typeSymbol(id, kind: "entity"))
            let expected = try XCTUnwrap(ResourcePreview.image(symbol, materials: materials))
            for models in [false, true] {
                let image = try XCTUnwrap(
                    ResourcePreview.catalog(id, kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion, models: models))
                XCTAssertEqual(image.pixels, expected.pixels)
            }
            XCTAssertNil(try ResourcePreview.mesh(id, kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        }
        XCTAssertNil(ResourcePreview.typeSymbol("example:block_display", kind: "entity"))
        let mob = try XCTUnwrap(ResourcePreview.catalog("minecraft:wither", kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        let effect = try XCTUnwrap(ResourcePreview.catalog("minecraft:wither", kind: "effect", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        XCTAssertNotEqual(mob.pixels, effect.pixels)
    }

    func testBlockOnlyResourcesUseTheirRealModelsWhenThereIsNoInventoryItem() throws {
        let materials = try TestResources.java1211Materials()
        let colors = [
            "", "white_", "orange_", "magenta_", "light_blue_", "yellow_", "lime_", "pink_", "gray_", "light_gray_", "cyan_", "purple_", "blue_", "brown_",
            "green_", "red_", "black_",
        ]
        var seen = Set<Data>()
        for color in colors {
            let id = "minecraft:" + color + "candle_cake"
            XCTAssertTrue(materials.guide?.entry(id)?.kinds.contains("block") == true)
            XCTAssertFalse(materials.guide?.entry(id)?.kinds.contains("item") == true)
            let image = try XCTUnwrap(ResourcePreview.catalog(id, kind: "block", materials: materials, dataVersion: MinecraftTarget.dataVersion), id)
            XCTAssertGreaterThan(image.pixels.enumerated().filter { $0.offset % 4 == 3 && $0.element > 0 }.count, 100, id)
            seen.insert(Data(image.pixels))
        }
        XCTAssertGreaterThan(seen.count, 12)
        XCTAssertNil(try ResourcePreview.catalog("example:missing_candle_cake", kind: "block", materials: materials, dataVersion: MinecraftTarget.dataVersion))
    }

    func testTypingFindsEveryResourceInTheCatalogAndRespectsTheFieldKind() async throws {
        let guide = ResourceGuide(
            entries: ["ghast", "blaze", "piglin", "warden"].map {
                .init(id: "minecraft:" + $0, name: $0.capitalized, kinds: ["entity"], description: "", tags: [], properties: [:])
            } + [
                .init(id: "example:ghast", name: "Cloud Spirit", kinds: ["entity"], description: "", tags: [], properties: [:]),
                .init(id: "minecraft:redstone_block", name: "Block of Redstone", kinds: ["block", "item"], description: "", tags: [], properties: [:]),
            ])
        let browser = ResourceBrowserSession(materials: nil, kind: nil, guide: guide, waitForSearch: {})
        for query in ["ghast", "minecraft:ghast", "blaze", "piglin", "warden", "example:ghast", "Cloud Spirit"] {
            browser.search = query
            await browser.update()
            let expected =
                query == "example:ghast" || query == "Cloud Spirit"
                ? "example:ghast" : "minecraft:" + query.replacingOccurrences(of: "minecraft:", with: "")
            XCTAssertEqual(browser.content?.entries.first?.id, expected)
        }
        browser.search = "ghast"
        await browser.update()
        XCTAssertEqual(Set(try XCTUnwrap(browser.content).entries.map(\.id)), ["minecraft:ghast", "example:ghast"])
        let picker = ResourceBrowserSession(materials: nil, kind: "block", guide: guide, waitForSearch: {}, accepts: { $0.id == "minecraft:redstone_block" })
        picker.search = "ghast"
        await picker.update()
        XCTAssertEqual(picker.content?.total, 0)
        picker.search = "redstone"
        await picker.update()
        XCTAssertEqual(picker.content?.entries.map(\.id), ["minecraft:redstone_block"])
    }

    func testBrowsingLoadsAndClicksDoNotUseTheTypingDelayButSearchChangesDo() async {
        let entries = (0..<80).map { index in
            ResourceGuide.Entry(
                id: "example:block_\(index)", name: String(format: "Block %02d", index), kinds: ["block"], description: "", tags: [], properties: [:])
        }
        let pauses = Mutex(0)
        let browser = ResourceBrowserSession(
            materials: nil, kind: "block", guide: ResourceGuide(entries: entries),
            waitForSearch: { pauses.withLock { $0 += 1 } })
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(pauses.withLock { $0 }, 0)
        browser.turnPage(1)
        await browser.update()
        XCTAssertEqual(browser.content?.index, 1)
        XCTAssertEqual(pauses.withLock { $0 }, 0)
        browser.search = "Block 79"
        await browser.update()
        XCTAssertEqual(browser.content?.entries.map(\.id), ["example:block_79"])
        XCTAssertEqual(pauses.withLock { $0 }, 1)
        browser.models.toggle()
        await browser.update()
        XCTAssertEqual(pauses.withLock { $0 }, 1)
        browser.search = "Block 78"
        await browser.update()
        XCTAssertEqual(pauses.withLock { $0 }, 2)
        XCTAssertEqual(browser.content?.entries.map(\.id), ["example:block_78"])
    }

    func testCancellingOneSearchStopsItsLoadingStateAndAllowsRetry() async {
        let guide = ResourceGuide(entries: [.init(id: "minecraft:stone", name: "Stone", kinds: ["block"], description: "", tags: [], properties: [:])])
        let browser = ResourceBrowserSession(materials: nil, kind: "block", guide: guide)
        let started = expectation(description: "Resource search started")
        let task = Task {
            started.fulfill()
            await browser.update()
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        await task.value
        XCTAssertFalse(browser.loading)
        XCTAssertTrue(browser.error.isEmpty)
        await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.entries.map(\.id), ["minecraft:stone"])
    }

    func testCancelledEarlierSearchDoesNotClearANewerSearchWithTheSameQuery() async throws {
        let worker = WorkPool(name: "Held resource browser", count: 1)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let occupied = expectation(description: "Resource worker held")
        let holding = Task {
            try await worker.run {
                occupied.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 5)
        let guide = ResourceGuide(entries: [.init(id: "minecraft:stone", name: "Stone", kinds: ["block"], description: "", tags: [], properties: [:])])
        let browser = ResourceBrowserSession(materials: nil, kind: "block", guide: guide, worker: worker)
        let oldStarted = expectation(description: "Old search started")
        let newStarted = expectation(description: "New search started")
        let old = Task {
            oldStarted.fulfill()
            await browser.update()
        }
        await fulfillment(of: [oldStarted], timeout: 5)
        let latest = Task {
            newStarted.fulfill()
            await browser.update()
        }
        await fulfillment(of: [newStarted], timeout: 5)
        old.cancel()
        await old.value
        XCTAssertTrue(browser.loading)
        release.signal()
        try await holding.value
        await latest.value
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.entries.map(\.id), ["minecraft:stone"])
    }

    func testSharedBlockCatalogIncludesEveryBlockWithoutHidingAir() throws {
        let guide = try ResourceGuide.catalog.get()
        let catalog = try XCTUnwrap(CreativeCatalog.bundled(version: "1.21.1"))
        let blocks = guide.entries.filter { $0.kinds.contains("block") }
        XCTAssertGreaterThan(blocks.count, 1000)
        let ordinary = ResourceCatalogPage(guide: guide, kind: "block", request: .init(search: "", page: 0), catalog: catalog)
        XCTAssertEqual(ordinary.total, blocks.count)
        XCTAssertEqual(ordinary.entries.first?.id, "minecraft:oak_log")
        for id in ["minecraft:air", "minecraft:cave_air", "minecraft:void_air"] {
            let found = ResourceCatalogPage(guide: guide, kind: "block", request: .init(search: id, page: 0), catalog: catalog)
            XCTAssertTrue(found.entries.contains { $0.id == id })
        }
        XCTAssertTrue(catalog.tabs.first { $0.id == "minecraft:natural_blocks" }?.entries.contains("minecraft:cactus") == true)
        XCTAssertFalse(catalog.tabs.first { $0.id == "minecraft:colored_blocks" }?.entries.contains("minecraft:red_sand") == true)
        XCTAssertEqual(
            catalog.tabs.filter { $0.entries.contains("minecraft:white_bed") }.map(\.id), ["minecraft:colored_blocks", "minecraft:functional_blocks"])
    }

    func testBrowsePagesAndSearchStayWithinTheFieldsResourceKind() async {
        let entries =
            (0..<80).map { index in
                ResourceGuide.Entry(
                    id: "example:block_\(index)", name: String(format: "Block %02d", index), kinds: ["block", "item"], description: "Building material",
                    tags: [index < 40 ? "minecraft:logs" : "minecraft:wool"], properties: [:])
            } + [
                .init(id: "minecraft:diamond", name: "Diamond", kinds: ["item"], description: "", tags: [], properties: [:]),
                .init(id: "minecraft:chest_minecart", name: "Chest Minecart", kinds: ["entity"], description: "Vehicle", tags: [], properties: [:]),
            ]
        let guide = ResourceGuide(entries: entries)
        for kind in ["block", "item", "entity"] {
            let browser = ResourceBrowserSession(materials: nil, kind: kind, guide: guide)
            await browser.update()
            var seen = Set<String>()
            while let content = browser.content {
                XCTAssertTrue(browser.isCurrent)
                XCTAssertLessThanOrEqual(content.entries.count, 36)
                XCTAssertTrue(content.entries.allSatisfy { $0.kinds.contains(kind) })
                seen.formUnion(content.entries.map(\.id))
                if browser.page + 1 == content.count { break }
                browser.turnPage(1)
                XCTAssertFalse(browser.isCurrent)
                await browser.update()
            }
            XCTAssertEqual(seen, Set(entries.filter { $0.kinds.contains(kind) }.map(\.id)))
            browser.search = "Block 79"
            await browser.update()
            XCTAssertEqual(browser.page, 0)
            XCTAssertEqual(browser.content?.entries.map(\.id), kind == "entity" ? [] : ["example:block_79"])
            browser.search = ""
            await browser.update()
            XCTAssertEqual(browser.content?.total, entries.filter { $0.kinds.contains(kind) }.count)
            browser.search = "no-such-resource"
            await browser.update()
            XCTAssertEqual(browser.content?.total, 0)
            XCTAssertTrue(browser.isCurrent)
        }
    }

    func testLoadedIconsAndRapidQueriesKeepOnlyTheLatestSearch() async throws {
        let materials = try TestResources.materials()
        let browser = ResourceBrowserSession(materials: materials, kind: "block")
        browser.search = "stone"
        let old = Task { await browser.update() }
        await Task.yield()
        browser.search = "birch log"
        await browser.update()
        await old.value
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.entries.first?.id, "minecraft:birch_log")
        XCTAssertNotNil(browser.images["minecraft:birch_log"])
        XCTAssertLessThanOrEqual(browser.images.count, 36)
        browser.search = "no-such-resource"
        await browser.update()
        XCTAssertTrue(browser.images.isEmpty)
        XCTAssertTrue(browser.content?.entries.isEmpty == true)
    }
}
