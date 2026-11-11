import AppKit
import Editing
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CompactPaintContextTests: XCTestCase {
    private var frames: [String: CGRect] = [:]

    func testCatalogKeepsItsStartWhenContentChangesWithoutOpeningSelectionOrNumericFields() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        session.choosePaletteTab(.items)
        let size = CGSize(width: 1040, height: 650)
        let host = NSHostingView(
            rootView: WorkspaceSceneControls(session: session, editing: editing)
                .font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()
                .onWorkspaceToolFramesChange { self.frames = $0 })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        defer {
            window.contentView = nil
            window.close()
        }
        await settle(host, session: session)
        let initial = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        XCTAssertGreaterThan(initial.height, 100)
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
        for (tab, identifier, name) in [
            (ScenePaletteTab.items, "minecraft:experience_bottle", "Experience Bottle"), (.entities, "minecraft:pig", "Pig"),
        ] {
            session.choosePaletteTab(tab)
            session.choosePalette(identifier, kind: tab.kind)
            await session.palettePlacement.wait()
            await settle(host, session: session)
            XCTAssertTrue(editing.isStamping)
            XCTAssertEqual(editing.placementName, name)
            let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
            XCTAssertEqual(catalog.minY, initial.minY, accuracy: 0.5, name)
            XCTAssertEqual(catalog.minX, initial.minX, accuracy: 0.5)
            XCTAssertEqual(catalog.width, initial.width, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(catalog.height, 232)
            XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
            let hints = hints(host)
            XCTAssertNotNil(hints.first { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true })
            for prefix in ["Placement destination", "Copy spacing", "Current paste options", "Follow cursor", "Place blocks", "Place entities"] {
                XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, prefix)
            }
            XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Copy placement options\n") == true })
        }
        let blocks = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, 0], objects: [])
        try session.placeCopy(blocks, blocks: true, creatures: true)
        await settle(host, session: session)
        let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        XCTAssertEqual(catalog.minY, initial.minY, accuracy: 0.5)
        XCTAssertEqual(catalog.minX, initial.minX, accuracy: 0.5)
        XCTAssertEqual(catalog.width, initial.width, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(catalog.height, 232)
        let options = try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix("Copy placement options\n") == true })
        XCTAssertEqual(options.bounds.size, CGSize(width: 28, height: 28))
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    private func settle(_ host: NSView, session: DocumentSession) async {
        await waitForLayout(
            host,
            until: { _ in
                guard let panel = self.frames["overlay.context"] ?? self.frames["layout.context"],
                    let catalog = session.sceneOverlayFrames["overlay.context.catalog"]
                else { return false }
                return abs(panel.minY - 8) < 0.5 && panel.insetBy(dx: -0.5, dy: -0.5).contains(catalog)
            })
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
    }
}
