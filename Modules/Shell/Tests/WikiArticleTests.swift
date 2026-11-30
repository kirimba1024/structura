import AppKit
import Assets
import DataUI
import PixelUI
import SwiftUI
import Synchronization
import XCTest

@testable import Shell

@MainActor final class WikiArticleTests: XCTestCase {
    func testBackAndEscapeReturnThroughArticlesAndKeepTheIndexSearchAndPage() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let wiki = session.wiki
        wiki.prepareIndex(materials: editing.exportMaterials)
        let browser = try XCTUnwrap(wiki.index)
        browser.search = ""
        await browser.update()
        browser.turnPage(1)
        await browser.update()
        let request = browser.request
        let entries = browser.content?.entries.map(\.id)
        let revision = await editing.document.revision
        session.choosePointerTool(.paint)
        session.openWiki("minecraft:stone")
        session.openWiki("minecraft:stone")
        XCTAssertTrue(session.openWikiURL(WikiArticle.source("Dirt")))
        XCTAssertEqual(wiki.entryID, "minecraft:dirt")
        session.escapeWorkspace()
        XCTAssertEqual(session.editorMode, .wiki)
        XCTAssertEqual(wiki.entryID, "minecraft:stone")
        XCTAssertTrue(wiki.goBack())
        XCTAssertNil(wiki.selectedTitle)
        XCTAssertFalse(wiki.canGoBack)
        XCTAssertTrue(wiki.index === browser)
        XCTAssertEqual(browser.request, request)
        XCTAssertEqual(browser.content?.entries.map(\.id), entries)
        session.escapeWorkspace()
        XCTAssertEqual(session.editorMode, .select)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        XCTAssertNil(editing.preview)
        let documentHistory = await editing.document.history()
        XCTAssertTrue(documentHistory.entries.isEmpty)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testUnknownLocalArticlesShowTheFinishedLookupAndKeepTheirBackDestination() async {
        let wiki = WikiSession()
        wiki.open(WikiSchema.Resource(resourceID: "minecraft:stone", kind: .block))
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.resource?.resourceID, "minecraft:stone")
        wiki.open(title: "Unprepared page", guide: nil)
        XCTAssertTrue(wiki.loading)
        await wiki.load(materials: nil)
        XCTAssertFalse(wiki.loading)
        XCTAssertTrue(wiki.failure.isEmpty)
        XCTAssertTrue(wiki.alternatives.isEmpty)
        XCTAssertNil(wiki.article)
        XCTAssertEqual(wiki.missingArticleDescription, "No local Wiki article is available for Unprepared page.")
        wiki.open(title: "Another page", guide: nil)
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.selectedTitle, "Unprepared page")
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.resource?.resourceID, "minecraft:stone")
        wiki.showIndex()
        XCTAssertNil(wiki.selectedTitle)
        XCTAssertFalse(wiki.loading)
        XCTAssertFalse(wiki.goBack())
    }

    func testRelatedWithinFamilyOpensExactBlockOrItemAndBackRestoresTheSource() async throws {
        for (source, destination, kind) in [("fern", "large_fern", WikiSchema.Kind.block), ("dirt", "farmland", .block), ("large_fern", "fern", .item)] {
            let wiki = WikiSession()
            defer { wiki.retire() }
            let origin = WikiSchema.Resource(resourceID: "minecraft:" + source, kind: .block)
            let target = WikiSchema.Resource(resourceID: "minecraft:" + destination, kind: kind)
            wiki.open(origin)
            await wiki.load(materials: nil)
            let page = try XCTUnwrap(wiki.article, wiki.failure)
            let related = try XCTUnwrap(page.related.first { $0.resource == target })
            wiki.scrollOffset = 73
            wiki.open(try XCTUnwrap(related.resource))
            await wiki.load(materials: nil)
            XCTAssertEqual(wiki.article?.resource, target)
            XCTAssertEqual(wiki.article?.article.identity.articleID, page.article.identity.articleID)
            XCTAssertNotNil(wiki.article?.summary)
            XCTAssertTrue(wiki.goBack())
            await wiki.load(materials: nil)
            XCTAssertEqual(wiki.article?.resource, origin)
            XCTAssertEqual(wiki.scrollOffset, 73)
            let blockPageID = wiki.pageID
            wiki.open(.init(resourceID: origin.resourceID, kind: .item))
            await wiki.load(materials: nil)
            XCTAssertEqual(wiki.article?.resource?.kind, .item)
            XCTAssertNotEqual(wiki.pageID, blockPageID)
            XCTAssertTrue(wiki.goBack())
            await wiki.load(materials: nil)
            XCTAssertEqual(wiki.article?.resource, origin)
        }
    }

    func testWikiIndexUsesCompactNamedStaticIconsAndOneHeader() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let wiki = session.wiki
        wiki.prepareIndex(materials: editing.exportMaterials)
        let browser = try XCTUnwrap(wiki.index)
        await browser.update()
        session.openWiki()
        let host = NSHostingView(rootView: WikiWorkspace(session: session, editing: editing, height: 650).buttonStyle(PixelButtonStyle()).hoverHints())
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 650)
        host.layoutSubtreeIfNeeded()
        func hints(_ view: NSView) -> [HoverHintTarget] {
            (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
        }
        await waitForLayout(host, when: { browser.isCurrent && hints(host).filter { !$0.visibleRect.isEmpty }.count >= 16 })
        let targets = hints(host)
        XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("3D previews\n") == true })
        XCTAssertFalse(browser.models)
        let cells = targets.filter { target in
            !target.visibleRect.isEmpty && target.accessibilityHelp()?.split(separator: "\n").contains(where: { $0.hasPrefix("minecraft:") }) == true
        }.map { $0.convert($0.bounds, to: host) }
        XCTAssertGreaterThanOrEqual(cells.count, 16)
        let rows = Dictionary(grouping: cells, by: { Int($0.midY.rounded()) })
        XCTAssertTrue(rows.values.contains { $0.count == 4 }, rows.mapValues { $0.count }.description)
        XCTAssertTrue(cells.allSatisfy { $0.minX >= 8 && $0.maxX <= 312 && $0.height <= 80 }, cells.description)
        let back = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Back · Esc\n") == true })
        let index = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Wiki index\n") == true })
        let backFrame = back.convert(back.bounds, to: host)
        let indexFrame = index.convert(index.bounds, to: host)
        let close = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Close Wiki\n") == true })
        let closeFrame = close.convert(close.bounds, to: host)
        XCTAssertLessThan(indexFrame.maxX, backFrame.minX)
        XCTAssertLessThan(backFrame.maxX, closeFrame.minX)
        XCTAssertLessThanOrEqual(closeFrame.maxX, 312.5)
        XCTAssertEqual(closeFrame.minY, indexFrame.minY, accuracy: 0.5)
        XCTAssertEqual(backFrame.minY, indexFrame.minY, accuracy: 0.5)
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("wiki-static-index.png"))
        }
        await session.shutdown()
    }

    func testArticleRoutesKeepWikiInternalAndRejectUnrelatedOrAdministrativeURLs() {
        XCTAssertEqual(WikiArticle.title(from: WikiArticle.source("Red Mushroom Block")), "Red Mushroom Block")
        XCTAssertNil(WikiArticle.title(from: URL(string: "https://example.com/w/Skeleton")!))
        XCTAssertNil(WikiArticle.title(from: URL(string: "https://minecraft.wiki/w/Special:Search")!))
        XCTAssertNil(WikiArticle.title(from: URL(string: "http://minecraft.wiki/w/Skeleton")!))
        let effect = WikiSchema.Resource(resourceID: "minecraft:wither", kind: .effect)
        XCTAssertEqual(WikiArticle.resource(for: "Wither_(effect)"), effect)
        XCTAssertEqual(WikiArticle.resource(for: "Wither (status effect)"), effect)
        XCTAssertNil(WikiArticle.resource(for: "Wither"))
        XCTAssertEqual(WikiArticle.source("Wither", resource: effect), WikiArticle.source("Wither (effect)"))
        let wiki = WikiSession()
        wiki.open(title: "Wither (effect)", guide: nil)
        XCTAssertEqual(wiki.entryID, "minecraft:wither")
        XCTAssertEqual(wiki.entryKind, "effect")
    }

    func testLocalSelectionUsesTheGivenReferenceAndOnlyTheExplicitWebActionLeavesIt() {
        let entry = ResourceGuide.Entry(
            id: "minecraft:skeleton", name: "Skeleton", kinds: ["entity"], description: "A ranged hostile creature.", tags: [], properties: [:])
        let guide = ResourceGuide(entries: [entry])
        let wiki = WikiSession()
        var opened: [URL] = []
        wiki.open(title: "Skeleton", guide: guide)
        XCTAssertEqual(wiki.entryID, entry.id)
        XCTAssertEqual(wiki.selectedTitle, entry.name)
        XCTAssertTrue(opened.isEmpty)
        wiki.browse(guide: guide) { opened.append($0) }
        XCTAssertEqual(opened, [WikiArticle.source("Skeleton")])
        wiki.showIndex()
        XCTAssertNil(wiki.entryID)
        XCTAssertNil(wiki.selectedTitle)
        wiki.browse(guide: guide) { opened.append($0) }
        XCTAssertEqual(opened.count, 1)
        wiki.open(title: "A reference not prepared yet", guide: guide)
        XCTAssertNil(wiki.entryID)
        XCTAssertEqual(wiki.selectedTitle, "A reference not prepared yet")
    }

    func testBookRouteIsLocalWithoutHTTPRequestOrDocumentEditAndBusyCannotFallBackToBrowser() async throws {
        UnexpectedWikiRequest.requests.withLock { $0 = 0 }
        URLProtocol.registerClass(UnexpectedWikiRequest.self)
        defer { URLProtocol.unregisterClass(UnexpectedWikiRequest.self) }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entry = try XCTUnwrap(editing.exportMaterials?.guide?.entry("minecraft:stone"))
        let source = try XCTUnwrap(entry.wiki)
        let revision = await editing.document.revision
        XCTAssertTrue(session.openWikiURL(source))
        XCTAssertEqual(session.editorMode, .wiki)
        XCTAssertEqual(session.wiki.entryID, entry.id)
        let input = session.sceneInputRevision
        session.openWiki()
        XCTAssertEqual(session.sceneInputRevision, input)
        session.sheet = .goTo
        XCTAssertTrue(session.openWikiURL(WikiArticle.source("Skeleton")))
        XCTAssertEqual(session.wiki.entryID, entry.id)
        XCTAssertTrue(editing.statusModel.actionError?.contains("before opening Wiki") == true)
        session.sheet = nil
        XCTAssertFalse(session.openWikiURL(URL(string: "https://example.com/reference")!))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(UnexpectedWikiRequest.requests.withLock { $0 }, 0)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertNil(editing.preview)
        let documentHistory = await editing.document.history()
        XCTAssertTrue(documentHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testWikiShowsLocalReferenceWithoutCacheDownloadRefreshOrRawStateControls() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openWiki("minecraft:stone")
        let host = NSHostingView(rootView: WikiWorkspace(session: session, editing: editing, height: 650).buttonStyle(PixelButtonStyle()).hoverHints())
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 650)
        func hints(_ view: NSView) -> [HoverHintTarget] {
            (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
        }
        await waitForLayout(
            host,
            when: {
                !session.wiki.loading && session.wiki.article?.resource?.resourceID == "minecraft:stone"
                    && hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Open current wiki article on the web\n") == true }
            })
        let targets = hints(host)
        let text = targets.compactMap { $0.accessibilityHelp() }
        XCTAssertTrue(text.contains { $0.hasPrefix("Wiki index\n") })
        XCTAssertTrue(text.contains { $0.hasPrefix("Open current wiki article on the web\n") })
        for prefix in ["Cache resource wiki", "Stop wiki caching", "Refresh wiki article", "Download", "Possible values"] {
            XCTAssertFalse(text.contains { $0.hasPrefix(prefix) }, prefix)
        }
        let web = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Open current wiki article on the web\n") == true })
        XCTAssertGreaterThanOrEqual(web.convert(web.bounds, to: host).minX, 8)
        XCTAssertLessThanOrEqual(web.convert(web.bounds, to: host).maxX, 312)
        await session.shutdown()
    }

    func testMainWikiAndBookLinkLeaveIsolationAndKeepTheirResourceTarget() async throws {
        for book in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let bytes = try Data(contentsOf: fixture.file)
            await fixture.open()
            let root = fixture.session
            let editing = try XCTUnwrap(root.editing)
            editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 2, y: 0, z: 2)))
            await editing.waitForSelection()
            root.isolateSelection()
            await root.workshop.waitUntilReady()
            let child = try XCTUnwrap(root.workshop.activeEditor, book ? "Capture for book route" : "Capture for main Wiki route")
            XCTAssertTrue(child.editing?.isNewStructure == true)
            if book { XCTAssertTrue(child.openWikiURL(WikiArticle.source("Piglin"))) } else { child.openWiki("minecraft:piglin") }
            XCTAssertNil(root.workshop.activeEditor)
            XCTAssertEqual(root.editorMode, .wiki)
            XCTAssertEqual(root.wiki.entryID, "minecraft:piglin")
            XCTAssertEqual(root.wiki.selectedTitle, "Piglin")
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await root.shutdown()
        }
    }
}

private final class UnexpectedWikiRequest: URLProtocol, @unchecked Sendable {
    static let requests = Mutex(0)
    override class func canInit(with request: URLRequest) -> Bool {
        guard request.url?.host == "minecraft.wiki" else { return false }
        requests.withLock { $0 += 1 }
        return true
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
