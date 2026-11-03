import AppKit
import Assets
import Concurrency
import DataUI
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class WikiEditorialTests: XCTestCase {
    func testFamilyBooksDetailsAndRelatedKeepTheirLocalAddressAndScroll() async throws {
        let wiki = WikiSession()
        wiki.open(title: "Planks", guide: nil)
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.article.identity.articleID, "minecraft:topic/planks")
        wiki.scrollOffset = 180
        wiki.showDetails()
        await wiki.load(materials: nil)
        XCTAssertTrue(wiki.showsDetails)
        XCTAssertEqual(wiki.scrollOffset, 0)
        wiki.open(articleID: "minecraft:topic/fence_gate")
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.name, "Fence Gate")
        XCTAssertFalse(wiki.showsDetails)
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: nil)
        XCTAssertTrue(wiki.showsDetails)
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.scrollOffset, 180)
        XCTAssertFalse(wiki.showsDetails)
        XCTAssertEqual(wiki.article?.recipes.count, 1)
        wiki.open(WikiSchema.Resource(resourceID: "minecraft:warped_planks", kind: .block))
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.name, "Warped Planks")
        XCTAssertEqual(wiki.article?.recipes.first?.recipeRef, "minecraft:warped_planks")
        let variantView = host(
            WikiArticleCard(
                page: try XCTUnwrap(wiki.article), library: try XCTUnwrap(wiki.library), materials: nil, open: { _ in }, openResource: { _ in }, showDetails: {}
            ))
        XCTAssertTrue(hints(variantView).contains { $0.accessibilityHelp()?.hasPrefix("Choose variant\n") == true })
        wiki.open(articleID: "minecraft:item/stick")
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.name, "Stick")
        XCTAssertEqual(wiki.entryID, "minecraft:stick")
        XCTAssertEqual(wiki.entryKind, "item")
    }

    func testBookAmbiguityAndKindNamesDoNotBorrowAnotherRegistryArticle() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let wiki = WikiSession()
        let chicken = try XCTUnwrap(guide.entry("minecraft:chicken"))
        XCTAssertEqual(CatalogChoice.resource(chicken, kind: "entity").name, "Chicken")
        XCTAssertEqual(CatalogChoice.resource(chicken, kind: "item").name, "Raw Chicken")
        for (query, kind) in [("Chicken", "entity"), ("Raw  Chicken", "item")] {
            let results = ResourceCatalogPage(guide: guide, kind: nil, request: .init(search: query, category: nil, page: 0))
            XCTAssertEqual(results.choices.first?.identifier, "minecraft:chicken")
            XCTAssertEqual(results.choices.first?.kind, kind)
        }
        wiki.open(title: "Chicken", guide: guide)
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.entryKind, "entity")
        XCTAssertEqual(wiki.selectedTitle, "Chicken")
        wiki.open(title: "Raw Chicken", guide: guide)
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.entryKind, "item")
        wiki.open(title: "Wither", guide: guide)
        await wiki.load(materials: materials)
        XCTAssertNil(wiki.entryID)
        XCTAssertEqual(Set(wiki.alternatives.flatMap(\.kinds)), [.entity, .effect])
        wiki.open(try XCTUnwrap(wiki.alternatives.first { $0.kinds == [.effect] }))
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.entryKind, "effect")
        XCTAssertEqual(wiki.article?.article.identity.articleID, "minecraft:effect/wither")
        XCTAssertEqual(wiki.webURL(in: guide), WikiArticle.source("Wither (effect)"))
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.alternatives.count, 2)
        wiki.open(.resource(.init(id: "mod:skeleton", name: "Skeleton", kinds: ["entity"], description: "", tags: [], properties: [:]), kind: "entity"))
        await wiki.load(materials: materials)
        XCTAssertNil(wiki.article)
        XCTAssertNil(wiki.webURL(in: guide))
        wiki.open(title: "Planks", guide: guide)
        await wiki.load(materials: MaterialLibrary(textures: [], layers: [:], guide: guide))
        XCTAssertNil(wiki.library)
        XCTAssertNil(wiki.article)
    }

    func testCancelledOldReadCannotClearANewerReadAndRetirementRejectsItsResult() async throws {
        let worker = WorkPool(name: "Held Wiki read", count: 1)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let occupied = expectation(description: "Wiki worker held")
        let holding = Task {
            try await worker.run {
                occupied.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 5)
        let wiki = WikiSession()
        wiki.open(title: "Planks", guide: nil)
        let oldStarted = expectation(description: "Old read started")
        let newStarted = expectation(description: "New read started")
        let old = Task {
            oldStarted.fulfill()
            await wiki.load(materials: nil, worker: worker)
        }
        await fulfillment(of: [oldStarted], timeout: 5)
        let latest = Task {
            newStarted.fulfill()
            await wiki.load(materials: nil, worker: worker)
        }
        await fulfillment(of: [newStarted], timeout: 5)
        old.cancel()
        await old.value
        XCTAssertTrue(wiki.loading)
        wiki.retire()
        release.signal()
        try await holding.value
        await latest.value
        XCTAssertNil(wiki.article)
        XCTAssertNil(wiki.library)
        XCTAssertFalse(wiki.loading)
        wiki.reset()
        wiki.open(title: "Skeleton", guide: nil)
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.name, "Skeleton")
    }

    func testChangingClientWithTheSameSurfaceFingerprintDropsTheOldArticleAndCatalog() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let wiki = session.wiki
        func materials(_ version: String, id: String, name: String) -> MaterialLibrary {
            MaterialLibrary(
                textures: [], layers: [:],
                guide: ResourceGuide(entries: [
                    .init(id: id, name: name, kinds: ["block", "item"], description: "", tags: [], properties: [:])
                ]), creativeCatalog: .init(version: version, tabs: [], search: [id]))
        }
        let original = materials("1.21.1", id: "minecraft:oak_planks", name: "Oak Planks")
        let replacement = materials("26.3", id: "example:new_block", name: "New Block")
        XCTAssertEqual(original.fingerprint, replacement.fingerprint)
        editing.exportMaterials = original
        session.openWiki("minecraft:oak_planks")
        let view = host(WikiWorkspace(session: session, editing: editing, height: 450))
        defer { view.rootView = AnyView(EmptyView()) }
        for _ in 0..<100 {
            view.layoutSubtreeIfNeeded()
            if wiki.article != nil, !wiki.loading { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(wiki.article?.article.identity.articleID, "minecraft:topic/planks")
        let firstBrowser = try XCTUnwrap(wiki.index)
        firstBrowser.search = "Oak"
        wiki.prepareIndex(materials: original)
        XCTAssertTrue(wiki.index === firstBrowser)
        XCTAssertEqual(wiki.index?.search, "Oak")
        editing.exportMaterials = replacement
        for _ in 0..<100 {
            view.layoutSubtreeIfNeeded()
            if wiki.index?.materials?.identity == replacement.identity, !wiki.loading { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(wiki.article == nil, "Changing clients must discard the previous prepared article")
        XCTAssertNil(wiki.library)
        let browser = try XCTUnwrap(wiki.index)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.map(\.identifier), ["example:new_block"])
        await session.shutdown()
    }

    func testExemplarsFit304PointsWithRealPreviewsRecipesAndReadableChildrenAtBothScales() async throws {
        let materials = try TestResources.java1211Materials()
        let wiki = WikiSession()
        for id in ["minecraft:oak_planks", "minecraft:oak_fence_gate", "minecraft:skeleton"] {
            let entry = try XCTUnwrap(materials.guide?.entry(id))
            wiki.open(entry)
            await wiki.load(materials: materials)
            let page = try XCTUnwrap(wiki.article)
            let library = try XCTUnwrap(wiki.library)
            let host = host(
                WikiArticleCard(page: page, library: library, materials: materials, open: { _ in }, openResource: { _ in }, showDetails: {}).padding(8).frame(
                    width: 304))
            for _ in 0..<100 {
                host.layoutSubtreeIfNeeded()
                if hints(host).contains(where: { $0.accessibilityHelp()?.contains("3D model rendered") == true }) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, 304, accuracy: 0.5)
            let preview = try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix(page.name + " preview\n") == true })
            XCTAssertEqual(preview.bounds.width, 112, accuracy: 0.5)
            XCTAssertEqual(preview.bounds.height, 112, accuracy: 0.5)
            XCTAssertTrue(preview.accessibilityHelp()?.contains("3D model rendered") == true, id)
            for child in hints(host) {
                let rect = child.convert(child.bounds, to: host)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5, id)
                XCTAssertLessThanOrEqual(rect.maxX, 304.5, id)
                XCTAssertGreaterThan(rect.height, 0, id)
            }
            XCTAssertEqual(hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Java 1.21.1 recipe\n") == true }.count, id.contains("skeleton") ? 0 : 1)
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    try capture(host, scale: scale).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("wiki-" + id.dropFirst(10) + "-\(scale)x.png"))
                }
            }
            let details = self.host(
                WikiArticleCard(page: page, library: library, materials: materials, details: true, open: { _ in }, openResource: { _ in }, showDetails: {})
                    .padding(8).frame(width: 304))
            details.frame.size = details.fittingSize
            details.layoutSubtreeIfNeeded()
            for child in hints(details) {
                let rect = child.convert(child.bounds, to: details)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5, id)
                XCTAssertLessThanOrEqual(rect.maxX, 304.5, id)
                XCTAssertGreaterThan(rect.height, 0, id)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    try capture(details, scale: scale).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("wiki-" + id.dropFirst(10) + "-details-\(scale)x.png"))
                }
            }
        }
    }

    func testRenderedBackRestoresTheActualScrollPosition() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let materials = try TestResources.java1211Materials()
        fixture.session.open(fixture.file, preparedMaterials: materials)
        await fixture.session.waitForOpening()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openWiki("minecraft:oxidized_cut_copper_stairs")
        XCTAssertEqual(editing.exportMaterials?.objects?.version, WikiLibrary.referenceVersion)
        let view = host(WikiWorkspace(session: session, editing: editing, height: 450))
        view.sizingOptions = []
        view.frame.size = CGSize(width: 320, height: 450)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        XCTAssertFalse(window.isVisible)
        try await settleReader(view, wiki: session.wiki)
        view.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(scrolls(view).first)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(80))
        view.layoutSubtreeIfNeeded()
        let saved = session.wiki.scrollOffset
        XCTAssertGreaterThan(saved, 100, "clip=\(scroll.contentView.bounds), document=\(scroll.documentView?.bounds ?? .zero)")
        session.wiki.showDetails()
        try await Task.sleep(for: .milliseconds(100))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(session.wiki.goBack())
        try await settleReader(view, wiki: session.wiki, preview: false)
        try await Task.sleep(for: .milliseconds(80))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(session.wiki.scrollOffset, saved, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(scrolls(view).first).contentView.bounds.minY, saved, accuracy: 2)
        XCTAssertFalse(window.isVisible)
        await session.shutdown()
    }

    func testProcessingSmithingDynamicRecipesAndLongVariantsFit304Points() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let cases: [(String, WikiSchema.Kind)] = [
            ("cooked_beef", .item), ("netherite_pickaxe", .item), ("suspicious_stew", .item),
            ("light_gray_glazed_terracotta", .block), ("oxidized_cut_copper_stairs", .block), ("wither", .effect),
        ]
        for (id, kind) in cases {
            let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:" + id, kind: kind)))
            for details in [false, true] {
                let view = host(
                    WikiArticleCard(
                        page: page, library: library, materials: materials, details: details, open: { _ in }, openResource: { _ in }, showDetails: {}
                    )
                    .padding(8).frame(width: 304))
                view.frame.size = view.fittingSize
                var ready = false
                for _ in 0..<100 {
                    view.layoutSubtreeIfNeeded()
                    await Task.yield()
                    if WorkPool.inventory.outstanding == 0,
                        !hints(view).contains(where: {
                            let hint = $0.accessibilityHelp() ?? ""
                            return hint.contains("Preparing the local 3D model") || hint.contains("Type symbol.")
                        })
                    {
                        ready = true
                        break
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertTrue(ready, "Native artwork did not replace its loading symbol: " + id)
                view.frame.size = view.fittingSize
                view.layoutSubtreeIfNeeded()
                if !details, id == "cooked_beef" {
                    XCTAssertLessThanOrEqual(view.fittingSize.height, 464, "The food reference should fit a compact reading panel")
                }
                if !details, id == "netherite_pickaxe" {
                    XCTAssertLessThanOrEqual(view.fittingSize.height, 640, "The equipment reference should not regain empty rows")
                }
                for child in hints(view) {
                    let bounds = child.convert(child.bounds, to: view)
                    XCTAssertGreaterThanOrEqual(bounds.minX, -0.5, id)
                    XCTAssertLessThanOrEqual(bounds.maxX, 304.5, id)
                    XCTAssertGreaterThan(bounds.height, 0, id)
                }
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    for scale in [1, 2] {
                        try capture(view, scale: scale).write(
                            to: URL(fileURLWithPath: folder).appendingPathComponent("wiki-" + id + (details ? "-details" : "") + "-\(scale)x.png"))
                    }
                }
                view.rootView = AnyView(EmptyView())
            }
        }
    }

    private func host(_ content: some View) -> NSHostingView<AnyView> {
        PixelUI.registerFonts()
        let view = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light).hoverHints()))
        view.frame = NSRect(x: 0, y: 0, width: 304, height: 1200)
        view.layoutSubtreeIfNeeded()
        return view
    }
    private func hints(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints) }
    private func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
    private func settleReader(_ view: NSView, wiki: WikiSession, preview: Bool = true) async throws {
        for _ in 0..<200 {
            view.layoutSubtreeIfNeeded()
            if !wiki.loading, wiki.article != nil, let scroll = scrolls(view).first,
                scroll.contentView.bounds.height > 100,
                preview
                    ? hints(view).contains(where: { $0.accessibilityHelp()?.contains("3D model rendered") == true })
                    : abs(scroll.contentView.bounds.minY - wiki.scrollOffset) < 1
            {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail(
            "Wiki reader not ready: title=\(wiki.selectedTitle ?? "none"), article=\(wiki.article?.name ?? "none"), profile=\(wiki.library?.index.clientVersion ?? "none"), loading=\(wiki.loading), error=\(wiki.failure), scroll=\(scrolls(view).map { "\($0.contentView.bounds) / \($0.documentView?.bounds ?? .zero)" })"
        )
    }
    private func capture(_ view: NSView, scale: Int) throws -> Data {
        let image = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        image.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: image)
        return try XCTUnwrap(image.representation(using: .png, properties: [:]))
    }
}
