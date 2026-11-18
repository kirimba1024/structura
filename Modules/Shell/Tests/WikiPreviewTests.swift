import AppKit
import Assets
import DataUI
import Editing
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class WikiPreviewTests: XCTestCase {
    func testStaticIconAndRotatingModelStaySideBySideWithinThePreviewBudget() async throws {
        let materials = try TestResources.materials()
        let preview = CatalogPreview()
        let entry = try XCTUnwrap(materials.guide?.entry("minecraft:cow"))
        let host = makeHost(ResourceReferencePreview(entry: entry, materials: materials, preview: preview), width: 152, height: 92)
        try await waitForFrames(preview, identifier: entry.id, host: host)
        let icon = try target("2D icon", in: host)
        let model = try target("3D overview", in: host)
        let left = icon.convert(icon.bounds, to: host)
        let right = model.convert(model.bounds, to: host)
        XCTAssertEqual(left.size, CGSize(width: 72, height: 72))
        XCTAssertEqual(right.size, left.size)
        XCTAssertEqual(right.minX - left.maxX, 8, accuracy: 0.5)
        XCTAssertEqual(left.minY, right.minY, accuracy: 0.5)
        XCTAssertEqual(Set(preview.frames.map { "\($0.width)×\($0.height)" }).count, 1)
        XCTAssertTrue(preview.frames.allSatisfy { $0.width <= 128 && $0.height <= 128 })
        XCTAssertLessThanOrEqual(preview.frames.reduce(0) { $0 + $1.bytesPerRow * $1.height }, 5 * 1024 * 1024)
        let first = try XCTUnwrap(preview.frames.first?.dataProvider?.data) as Data
        if preview.frames.count == 72 {
            let quarter = try XCTUnwrap(preview.frames[18].dataProvider?.data) as Data
            XCTAssertNotEqual(first, quarter)
        }
        try snapshot(host, name: "wiki-dual-preview-cow")
    }

    func testArticleKeepsDocumentHistoryAndSourceUntouched() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let revision = await editing.document.revision
        session.openWiki("minecraft:stone")
        let host = makeHost(WikiWorkspace(session: session, editing: editing, height: 650), width: 320, height: 650)
        await waitForLayout(
            host, when: { session.wiki.article != nil && self.targets(host).contains { $0.accessibilityHelp()?.hasPrefix("3D model\n") == true } })
        let page = try XCTUnwrap(session.wiki.article)
        let model = WikiModelSession()
        await model.load(page.preview, materials: editing.exportMaterials)
        XCTAssertNotNil(model.projections.model, model.message)
        let surface = try target("3D model", in: host)
        XCTAssertEqual(surface.bounds.height, 168, accuracy: 0.5)
        let rect = surface.convert(surface.bounds, to: host)
        XCTAssertGreaterThanOrEqual(rect.minX, 8)
        XCTAssertLessThanOrEqual(rect.maxX, 312)
        XCTAssertTrue(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Reset view\n") == true })
        model.cancel()
        XCTAssertNil(editing.preview)
        let contentHistory = await editing.document.history()
        XCTAssertTrue(contentHistory.entries.isEmpty)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        try snapshot(host, name: "wiki-dual-preview-article")
        await session.shutdown()
    }

    func testFastEntryReplacementKeepsOnlyTheLatestModelAndUnavailableDoesNotBecomeReady() async throws {
        let materials = try TestResources.materials()
        let preview = CatalogPreview()
        let cow = try XCTUnwrap(materials.guide?.entry("minecraft:cow"))
        let stone = try XCTUnwrap(materials.guide?.entry("minecraft:stone"))
        let host = makeHost(ResourceReferencePreview(entry: cow, materials: materials, preview: preview), width: 152, height: 92)
        try await Task.sleep(for: .milliseconds(20))
        host.rootView = AnyView(ResourceReferencePreview(entry: stone, materials: materials, preview: preview).hoverHints())
        try await waitForFrames(preview, identifier: stone.id, host: host)
        XCTAssertEqual(preview.identifier, stone.id)
        let missing = ResourceGuide.Entry(id: "example:missing", name: "Missing", kinds: ["entity"], description: "", tags: [], properties: [:])
        host.rootView = AnyView(ResourceReferencePreview(entry: missing, materials: materials, preview: preview).hoverHints())
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if targets(host).contains(where: { $0.accessibilityHelp()?.contains("No supported local model") == true }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(preview.identifier, missing.id)
        XCTAssertTrue(preview.frames.isEmpty)
        XCTAssertTrue(try target("3D overview", in: host).accessibilityHelp()?.contains("No supported local model") == true)
    }

    private func makeHost(_ view: some View, width: CGFloat, height: CGFloat) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                view.font(Appearance.body).foregroundStyle(Appearance.ink)
                    .background(Appearance.paper).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func waitForFrames(_ preview: CatalogPreview, identifier: String, host: NSView) async throws {
        for _ in 0..<250 {
            host.layoutSubtreeIfNeeded()
            if preview.identifier == identifier, !preview.running, [1, 72].contains(preview.frames.count) { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Local preview did not finish within five seconds")
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    private func target(_ title: String, in host: NSView) throws -> HoverHintTarget {
        try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true })
    }

    private func snapshot(_ view: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
