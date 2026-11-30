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
    func testFamilyBooksAndRelatedKeepTheirLocalAddressAndScroll() async throws {
        let wiki = WikiSession()
        wiki.open(title: "Planks", guide: nil)
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.article.identity.articleID, "minecraft:topic/planks")
        wiki.scrollOffset = 180
        wiki.open(articleID: "minecraft:topic/fence_gate")
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.name, "Fence Gate")
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.scrollOffset, 180)
        XCTAssertEqual(wiki.article?.recipes.count, 1)
        wiki.open(WikiSchema.Resource(resourceID: "minecraft:warped_planks", kind: .block))
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.name, "Warped Planks")
        XCTAssertEqual(wiki.article?.recipes.first?.recipeRef, "minecraft:warped_planks")
        let variantView = host(
            WikiArticleCard(
                page: try XCTUnwrap(wiki.article), library: try XCTUnwrap(wiki.library), materials: nil, open: { _ in }, openResource: { _ in }
            ))
        XCTAssertFalse(hints(variantView).contains { $0.accessibilityHelp()?.hasPrefix("Choose variant\n") == true })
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
            let results = ResourceCatalogPage(guide: guide, kind: nil, request: .init(search: query, page: 0))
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
        XCTAssertEqual(
            Set(wiki.alternatives.map(\.bookResource)),
            [
                .init(resourceID: "minecraft:wither", kind: .entity), .init(resourceID: "minecraft:wither", kind: .effect),
            ])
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

    func testAmbiguousBookVariantsKeepTheirTypedAddressAndReturnToTheSameChoices() async throws {
        let wiki = WikiSession()
        wiki.open(title: "Music Disc", guide: nil)
        await wiki.load(materials: nil)
        let choices = wiki.alternatives.map(\.bookResource)
        XCTAssertEqual(choices.count, 19)
        XCTAssertEqual(Set(choices).count, choices.count)
        let shared = Set(wiki.alternatives.map(\.articleID))
        XCTAssertEqual(shared.count, 1)
        let list = wiki.selectedTitle
        for number in [11, 13] {
            let resource = WikiSchema.Resource(resourceID: "minecraft:music_disc_\(number)", kind: .item)
            let choice = try XCTUnwrap(wiki.alternatives.first { $0.bookResource == resource })
            XCTAssertEqual(wiki.alternativeNames[resource], "Music Disc \(number)")
            wiki.open(choice)
            await wiki.load(materials: nil)
            XCTAssertEqual(wiki.article?.resource, resource)
            XCTAssertTrue(wiki.goBack())
            await wiki.load(materials: nil)
            XCTAssertEqual(wiki.selectedTitle, list)
            XCTAssertEqual(wiki.alternatives.map(\.bookResource), choices)
        }
        for title in ["Banner Pattern", "Smithing Template"] {
            wiki.open(title: title, guide: nil)
            await wiki.load(materials: nil)
            let addresses = wiki.alternatives.map(\.bookResource)
            XCTAssertGreaterThan(addresses.count, 1, title)
            XCTAssertEqual(Set(addresses).count, addresses.count, title)
        }
    }

    func testAmbiguousBookUsesSharedPagingAndBackRestoresTheChosenPage() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        let wiki = session.wiki
        wiki.open(title: "Music Disc", guide: nil)
        let view = host(WikiWorkspace(session: session, editing: nil, height: 400))
        defer { view.rootView = AnyView(EmptyView()) }
        view.frame.size = CGSize(width: 320, height: 400)
        func nextPageIsVisible() -> Bool {
            hints(view).contains { $0.accessibilityHelp()?.hasPrefix("Next references page\n") == true }
        }
        func shows(_ record: WikiManifest.Record) -> Bool {
            hints(view).contains { $0.accessibilityHelp()?.hasSuffix("\n" + record.resourceID) == true }
        }
        await waitForLayout(view, when: { !wiki.loading && nextPageIsVisible() })
        let first = try XCTUnwrap(wiki.alternatives.first)
        XCTAssertTrue(shows(first))
        XCTAssertEqual(wiki.referencePage.count, 4)
        wiki.showReferencePage(1)
        let index = try XCTUnwrap(wiki.referencePage.rows.first)
        let chosen = wiki.alternatives[index]
        await waitForLayout(view, when: { shows(chosen) && !shows(first) })
        wiki.open(chosen)
        await waitForLayout(view, when: { !wiki.loading && wiki.article?.resource == chosen.bookResource })
        XCTAssertTrue(wiki.goBack())
        await waitForLayout(view, when: { !wiki.loading && shows(chosen) && nextPageIsVisible() })
        XCTAssertEqual(wiki.referencePage.index, 1)
        XCTAssertFalse(shows(first))
        await session.shutdown()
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
        await waitForLayout(view, when: { wiki.article?.article.identity.articleID == "minecraft:topic/planks" && !wiki.loading })
        XCTAssertEqual(wiki.article?.article.identity.articleID, "minecraft:topic/planks")
        let firstBrowser = try XCTUnwrap(wiki.index)
        firstBrowser.search = "Oak"
        wiki.prepareIndex(materials: original)
        XCTAssertTrue(wiki.index === firstBrowser)
        XCTAssertEqual(wiki.index?.search, "Oak")
        editing.exportMaterials = replacement
        await waitForLayout(view, when: { wiki.index?.materials?.identity == replacement.identity && !wiki.loading && wiki.article == nil })
        XCTAssertTrue(wiki.article == nil, "Changing clients must discard the previous prepared article")
        XCTAssertNil(wiki.library)
        let browser = try XCTUnwrap(wiki.index)
        await browser.update()
        XCTAssertEqual(browser.content?.choices.map(\.identifier), ["example:new_block"])
        let target = try XCTUnwrap(browser.content?.choices.first)
        wiki.open(target)
        await waitForLayout(
            view,
            when: { !wiki.loading && self.hints(view).contains { $0.accessibilityHelp() == "example:new_block" } })
        XCTAssertEqual(wiki.entryID, "example:new_block")
        XCTAssertEqual(wiki.selectedTitle, "New Block")
        XCTAssertNil(wiki.article)
        XCTAssertTrue(wiki.failure.isEmpty)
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
                WikiArticleCard(page: page, library: library, materials: materials, open: { _ in }, openResource: { _ in }).padding(8).frame(
                    width: 304))
            await waitForLayout(host)
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, 304, accuracy: 0.5)
            XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Details and sources\n") == true })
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
        await settleReader(view, wiki: session.wiki)
        view.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(scrolls(view).first)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        let requested = scroll.contentView.bounds.minY
        await waitForLayout(view, when: { abs(session.wiki.scrollOffset - requested) < 1 })
        let saved = session.wiki.scrollOffset
        XCTAssertGreaterThan(saved, 100, "clip=\(scroll.contentView.bounds), document=\(scroll.documentView?.bounds ?? .zero)")
        session.wiki.open(.init(resourceID: "minecraft:stone", kind: .block))
        await session.wiki.load(materials: materials)
        await waitForLayout(view)
        XCTAssertTrue(session.wiki.goBack())
        await settleReader(view, wiki: session.wiki, preview: false)
        await waitForLayout(
            view,
            when: {
                guard let scroll = self.scrolls(view).first else { return false }
                return abs(session.wiki.scrollOffset - saved) < 1 && abs(scroll.contentView.bounds.minY - saved) < 1
            })
        XCTAssertEqual(session.wiki.scrollOffset, saved, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(scrolls(view).first).contentView.bounds.minY, saved, accuracy: 2)
        XCTAssertFalse(window.isVisible)
        await session.shutdown()
    }

    func testBackRestoresTheNativeScrollAfterDelayedLootOrFinalMissingTable() async throws {
        let materials = try TestResources.java1211Materials()
        let noTable = MaterialLibrary(textures: [], layers: [:], creativeCatalog: .init(version: WikiLibrary.referenceVersion, tabs: [], search: []))
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let wiki = session.wiki
        let lootWorker = WorkPool(name: "Held Wiki loot", count: 1)
        let witch = WikiSchema.Resource(resourceID: "minecraft:witch", kind: .entity)
        let brewing = WikiSchema.Resource(resourceID: "minecraft:brewing_stand", kind: .block)
        session.openWiki(witch)
        let view = host(WikiWorkspace(session: session, editing: editing, height: 450, lootWorker: lootWorker))
        view.sizingOptions = []
        view.frame.size = CGSize(width: 320, height: 450)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }

        func maximum(_ scroll: NSScrollView) -> CGFloat {
            max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
        }

        for hasTable in [true, false] {
            await waitForLayout(
                view,
                when: {
                    !wiki.loading && wiki.article?.resource == witch
                        && self.hints(view).contains { $0.accessibilityHelp()?.hasPrefix("Loot amount · ") == true }
                })
            let scroll = try XCTUnwrap(scrolls(view).first)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: maximum(scroll)))
            scroll.reflectScrolledClipView(scroll.contentView)
            let saved = scroll.contentView.bounds.minY
            await waitForLayout(view, when: { abs(wiki.scrollOffset - saved) < 1 })
            XCTAssertGreaterThan(saved, 100)
            if !hasTable { editing.exportMaterials = noTable }
            wiki.open(brewing)
            await waitForLayout(view, when: { !wiki.loading && wiki.article?.resource == brewing && lootWorker.outstanding == 0 })

            let entered = expectation(description: "The loot worker is occupied before Back")
            let release = DispatchSemaphore(value: 0)
            let held = Task {
                try await lootWorker.run {
                    entered.fulfill()
                    _ = release.wait(timeout: .now() + 10)
                }
            }
            defer { release.signal() }
            await fulfillment(of: [entered], timeout: 5)
            XCTAssertTrue(wiki.goBack())
            await waitForLayout(
                view,
                when: {
                    guard let current = self.scrolls(view).first else { return false }
                    return !wiki.loading && wiki.article?.resource == witch && lootWorker.outstanding > 1 && maximum(current) + 20 < saved
                })
            XCTAssertEqual(wiki.scrollOffset, saved, accuracy: 1)

            release.signal()
            try await held.value
            await waitForLayout(
                view,
                when: {
                    guard let current = self.scrolls(view).first, lootWorker.outstanding == 0 else { return false }
                    let target = hasTable ? saved : min(saved, maximum(current))
                    return abs(wiki.scrollOffset - target) < 1 && abs(current.contentView.bounds.minY - target) < 1
                })
            let current = try XCTUnwrap(scrolls(view).first)
            let target = hasTable ? saved : min(saved, maximum(current))
            XCTAssertEqual(current.contentView.bounds.minY, target, accuracy: 1)
            XCTAssertEqual(wiki.scrollOffset, target, accuracy: 1)
            if !hasTable { XCTAssertLessThan(target + 20, saved) }
        }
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
            let view = host(
                WikiArticleCard(
                    page: page, library: library, materials: materials, open: { _ in }, openResource: { _ in }
                )
                .padding(8).frame(width: 304))
            view.frame.size = view.fittingSize
            await waitForLayout(
                view,
                when: {
                    let hints = self.hints(view)
                    return WorkPool.inventory.outstanding == 0 && !hints.isEmpty
                        && !hints.contains(where: {
                            let hint = $0.accessibilityHelp() ?? ""
                            return hint.contains("Preparing the local 3D model") || hint.contains("Type symbol.")
                        })
                })
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            for child in hints(view) {
                let bounds = child.convert(child.bounds, to: view)
                XCTAssertGreaterThanOrEqual(bounds.minX, -0.5, id)
                XCTAssertLessThanOrEqual(bounds.maxX, 304.5, id)
                XCTAssertGreaterThan(bounds.height, 0, id)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    try capture(view, scale: scale).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("wiki-" + id + "-full" + "-\(scale)x.png"))
                }
            }
            view.rootView = AnyView(EmptyView())
        }
    }

    private func host(_ content: some View) -> NSHostingView<AnyView> {
        let view = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light).hoverHints()))
        view.frame = NSRect(x: 0, y: 0, width: 304, height: 1200)
        view.layoutSubtreeIfNeeded()
        return view
    }
    private func hints(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints) }
    private func scrolls(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls) }
    private func settleReader(_ view: NSView, wiki: WikiSession, preview: Bool = true) async {
        await waitForLayout(
            view,
            when: {
                guard !wiki.loading, wiki.article != nil, let scroll = self.scrolls(view).first, scroll.contentView.bounds.height > 100 else { return false }
                return preview
                    ? self.hints(view).contains { $0.accessibilityHelp()?.hasPrefix("3D model\n") == true }
                    : abs(scroll.contentView.bounds.minY - wiki.scrollOffset) < 1
            })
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
