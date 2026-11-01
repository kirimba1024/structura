import AppKit
import Assets
import DataUI
import PixelUI
import SwiftUI
import TestSupport
import XCTest
@testable import Shell

@MainActor final class WikiSearchCoverageTests: XCTestCase {
    func testReferenceHistoryRetainsTheRegistryForIdenticalIdentifiers() throws {
        let entry = try XCTUnwrap(TestResources.java1211Materials().guide?.entry("minecraft:wither")),wiki = WikiSession()
        wiki.open(.resource(entry,kind: "effect")); wiki.open(.resource(entry,kind: "entity"))
        XCTAssertEqual(wiki.entryKind,"entity")
        XCTAssertTrue(wiki.goBack()); XCTAssertEqual(wiki.entryID,"minecraft:wither"); XCTAssertEqual(wiki.entryKind,"effect")
        wiki.showIndex(); XCTAssertNil(wiki.entryKind)
    }

    func testScopedEmptySearchHasAVisibleRecoveryAt304PointsAndKeepsTheQuery() async throws {
        let browser = ResourceBrowserSession(materials: try TestResources.java1211Materials(),kind: nil,waitForSearch: {})
        browser.search = "ghast"; browser.category = CreativeResourceGroup.redstone.rawValue
        await browser.update()
        XCTAssertEqual(browser.content?.total,0)
        XCTAssertEqual(browser.emptyMessage,"No matches in Redstone Blocks.")
        let host = makeHost(browser)
        await settle(host,browser: browser)
        let recovery = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Search all categories\n") == true })
        let bounds = recovery.convert(recovery.bounds,to: host)
        XCTAssertGreaterThanOrEqual(bounds.minX,8)
        XCTAssertLessThanOrEqual(bounds.maxX,296)
        XCTAssertGreaterThanOrEqual(bounds.height,28)
        try snapshot(host,name: "wiki-scoped-empty")
        browser.category = nil; await browser.update(); await settle(host,browser: browser)
        XCTAssertEqual(browser.search,"ghast")
        XCTAssertEqual(browser.content?.entries.first?.id,"minecraft:ghast")
        XCTAssertTrue(targets(host).contains { $0.accessibilityHelp() == "Ghast\nminecraft:ghast" })
        XCTAssertFalse(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Search all categories\n") == true })
        try snapshot(host,name: "wiki-global-ghast")
        browser.search = "resource_that_is_not_in_this_client"; await browser.update(); await settle(host,browser: browser)
        XCTAssertEqual(browser.content?.total,0)
        XCTAssertEqual(browser.emptyMessage,"No matching resources in this catalog.")
        try snapshot(host,name: "wiki-global-empty")
    }

    func testMissingClientExplainsThatTheFallbackContainsOnlyBlocks() async throws {
        let browser = ResourceBrowserSession(materials: nil,kind: nil,waitForSearch: {})
        browser.search = "ghast"; await browser.update()
        XCTAssertTrue(browser.isCurrent)
        XCTAssertEqual(browser.content?.total,0)
        XCTAssertEqual(browser.catalogNotice,"Only bundled blocks are available. Choose a Minecraft client in Settings for items, entities and effects.")
        let host = makeHost(browser); await settle(host,browser: browser)
        let search = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix("Search resources\n") == true })
        let bounds = search.convert(search.bounds,to: host)
        XCTAssertGreaterThanOrEqual(bounds.minX,8)
        XCTAssertLessThanOrEqual(bounds.maxX,296)
        try snapshot(host,name: "wiki-block-fallback")
        browser.search = "stone"; await browser.update(); await settle(host,browser: browser)
        XCTAssertNotNil(browser.catalogNotice)
        XCTAssertEqual(browser.content?.entries.first?.id,"minecraft:stone")
    }

    func testOfflineWikiIndexIncludesItemsMobsAndEffectsWithoutChangingOtherPickers() async throws {
        let wiki = WikiSession()
        wiki.prepareIndex(materials: nil)
        let browser = try XCTUnwrap(wiki.index)
        await browser.update()
        XCTAssertEqual(browser.content?.total,1620)
        XCTAssertEqual(browser.catalogNotice,"Offline reference. Choose a Minecraft client in Settings for previews.")
        for (query,identifier,kind) in [("Ghast","minecraft:ghast","entity"),("Raw Chicken","minecraft:chicken","item"),("Speed","minecraft:speed","effect")] {
            browser.search = query; await browser.update()
            let choice = try XCTUnwrap(browser.content?.choices.first)
            XCTAssertEqual(choice.identifier,identifier); XCTAssertEqual(choice.kind,kind)
            wiki.open(choice); await wiki.load(materials: nil)
            XCTAssertEqual(wiki.article?.resource,.init(resourceID: identifier,kind: try XCTUnwrap(WikiSchema.Kind(rawValue: kind))))
            XCTAssertTrue(wiki.goBack())
        }
    }

    func testGlobalMobSearchAndExplicitPagedCategorySurviveWikiBackWithoutDocumentChanges() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),wiki = session.wiki
        let bytes = try Data(contentsOf: fixture.file),revision = await editing.document.revision
        wiki.prepareIndex(materials: editing.exportMaterials)
        let browser = try XCTUnwrap(wiki.index)
        browser.category = CreativeResourceGroup.redstone.rawValue; browser.search = "minecraft:ghast"
        await browser.update()
        let ghast = try XCTUnwrap(browser.content?.entries.first)
        XCTAssertEqual(ghast.id,"minecraft:ghast")
        XCTAssertNil(browser.category)
        let global = browser.request
        wiki.open(ghast); XCTAssertTrue(wiki.goBack())
        XCTAssertEqual(browser.request,global)
        browser.search = ""; browser.category = "minecraft:building_blocks"
        await browser.update(); browser.turnPage(1); await browser.update()
        XCTAssertEqual(browser.page,1)
        let request = browser.request,entries = try XCTUnwrap(browser.content).entries.map(\.id)
        wiki.open(try XCTUnwrap(browser.content?.entries.first)); wiki.open(ghast)
        XCTAssertTrue(wiki.goBack()); XCTAssertTrue(wiki.goBack())
        XCTAssertTrue(wiki.index === browser)
        XCTAssertEqual(browser.request,request)
        XCTAssertEqual(browser.content?.entries.map(\.id),entries)
        let after = await editing.document.revision
        XCTAssertEqual(after,revision)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }

    private func makeHost(_ browser: ResourceBrowserSession) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(ResourceBrowser(browser: browser,selected: "",showsHeader: false,
            embedded: true,showsNames: true,allows3DPreviews: false,choose: { _ in }).hoverHints()))
        host.frame = CGRect(x: 0,y: 0,width: 304,height: 480)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func settle(_ host: NSView,browser: ResourceBrowserSession) async {
        for _ in 0..<150 {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
            guard browser.isCurrent,let content = browser.content else { continue }
            let hint = content.total == 0 && browser.category != nil ? "Search all categories\n"
                : content.entries.first.map { $0.name+"\n"+$0.id } ?? "Search resources\n"
            if targets(host).contains(where: { !$0.visibleRect.isEmpty && $0.accessibilityHelp()?.hasPrefix(hint) == true }) { return }
        }
        XCTFail("The current resource query and its visible controls did not finish")
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    private func snapshot(_ host: NSView,name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1,2] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: 304*scale,pixelsHigh: 480*scale,
                bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds,to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png,properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name+"-\(scale)x.png"))
        }
    }
}
