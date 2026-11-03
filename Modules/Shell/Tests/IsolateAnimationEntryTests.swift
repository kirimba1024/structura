import Analysis
import AppKit
import CoreText
import Document
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateAnimationEntryTests: XCTestCase {
    func testWorkspaceMapsExposesAnimationsAndSceneSelectionUpdatesThePlaybackContent() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:cow")
        defer { fixture.remove() }
        var value = fixture.value
        guard case .compound(var fields)? = value.entities?.first else { return XCTFail("Expected a saved creature") }
        fields["Health"] = .float(20)
        fields["Foreign"] = .long(99)
        value.entities?[0] = .compound(fields)
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        let revision = await source.document.revision
        let history = await source.document.history()
        source.select(.init(.zero, .init(x: 15, y: 3, z: 7)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let session = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        session.revealSidePanels()
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNil(editing.selectedEntity)
        let maps = host(WorkspaceMaps(session: session, height: 600), height: 600)
        let panel = host(IsolateAnimationPanel(session: session, editing: editing), height: 240)
        try await settle(maps)
        try await settle(panel)
        let animations = try XCTUnwrap(
            descendants(maps).compactMap { $0 as? HoverHintTarget }.first {
                $0.accessibilityHelp()?.hasPrefix("Animations\n") == true
            })
        let frame = animations.convert(animations.bounds, to: maps)
        XCTAssertEqual(frame.height, 28, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(frame.minX, 0)
        XCTAssertLessThanOrEqual(frame.maxX, 304)
        XCTAssertLessThanOrEqual(frame.maxY, 56)
        XCTAssertEqual(try XCTUnwrap(menus(panel).first).itemTitles, ["Still"])
        let content = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        let expected = try XCTUnwrap(WorldEntity.read(.list(type: 10, content.entities ?? [])).first)
        session.selectMapEntity(MapEntity(name: expected.id, position: try EntityTree.block(expected.data), entity: expected))
        await editing.waitForSelection()
        try await settle(panel)
        XCTAssertEqual(editing.selectedEntity, expected)
        let menu = try XCTUnwrap(menus(panel).first)
        XCTAssertEqual(menus(panel).count, 1)
        XCTAssertEqual(menu.itemTitles, ["Still", "Hurt"])
        menu.selectItem(withTitle: "Hurt")
        menu.sendAction(menu.action, to: menu.target)
        await session.modelPlayback.preparation.wait()
        XCTAssertEqual(session.modelPlayback.clip, .hurt)
        XCTAssertEqual(session.modelPlayback.hurtKey(in: editing), try EntityTree.digest(EntityTree.renderNode(expected.data)))
        session.modelPlayback.seek(0.25)
        XCTAssertEqual(session.modelPlayback.time(), 0.25, accuracy: 0.001)
        XCTAssertTrue(session.modelPlayback.paused)
        menu.selectItem(withTitle: "Still")
        menu.sendAction(menu.action, to: menu.target)
        XCTAssertEqual(session.modelPlayback.clip, .still)
        XCTAssertEqual(editing.selectedEntity?.data, expected.data)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        let afterRevision = await source.document.revision
        let afterHistory = await source.document.history()
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }

    func testIdleCanStillBePausedAndStoppedThroughTheEntryAfterClearingTheSelectedCreature() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Interactive playback respects the system Reduce Motion setting")
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(.init(.zero, .init(x: 15, y: 3, z: 7)))
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let session = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true
        await projections.waitUntilIdle()
        await editing.isolationWork.wait()
        XCTAssertTrue(editing.isolatedTerrain?.hasAnimatedEntities == true)
        let content = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        let selected = try XCTUnwrap(WorldEntity.read(.list(type: 10, content.entities ?? [])).first)
        session.selectMapEntity(MapEntity(name: selected.id, position: try EntityTree.block(selected.data), entity: selected))
        await editing.waitForSelection()
        await editing.isolationWork.wait()
        XCTAssertNotNil(editing.selectedEntity)
        let panel = host(IsolateAnimationPanel(session: session, editing: editing), height: 240)
        try await settle(panel)
        let menu = try XCTUnwrap(menus(panel).first)
        XCTAssertTrue(menu.itemTitles.contains("Idle"))
        menu.selectItem(withTitle: "Idle")
        menu.sendAction(menu.action, to: menu.target)
        XCTAssertEqual(session.modelPlayback.clip, .idle)
        session.clearSelection()
        await editing.waitForSelection()
        try await settle(panel)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(session.modelPlayback.clip, .idle)
        XCTAssertEqual(menus(panel).count, 1)
        let remaining = try XCTUnwrap(menus(panel).first)
        XCTAssertEqual(remaining.itemTitles, ["Still", "Idle"])
        XCTAssertTrue(hints(panel).contains { $0.accessibilityHelp()?.hasPrefix("Pause animation\n") == true })
        session.modelPlayback.toggle()
        try await settle(panel)
        XCTAssertTrue(session.modelPlayback.paused)
        XCTAssertTrue(hints(panel).contains { $0.accessibilityHelp()?.hasPrefix("Play animation\n") == true })
        remaining.selectItem(withTitle: "Still")
        remaining.sendAction(remaining.action, to: remaining.target)
        XCTAssertEqual(session.modelPlayback.clip, .still)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }

    private func host(_ view: some View, height: CGFloat) -> NSHostingView<AnyView> {
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        let host = NSHostingView(rootView: AnyView(view.font(Appearance.body).foregroundStyle(Appearance.ink).hoverHints()))
        host.frame = CGRect(x: 0, y: 0, width: 304, height: height)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func hints(_ view: NSView) -> [HoverHintTarget] { descendants(view).compactMap { $0 as? HoverHintTarget } }
    private func menus(_ view: NSView) -> [NSPopUpButton] {
        descendants(view).compactMap { $0 as? NSPopUpButton }.filter { $0.itemTitles.first == "Still" }
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        view.layoutSubtreeIfNeeded()
    }
}
