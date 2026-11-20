import Analysis
import AppKit
import Document
import Editing
import Formats
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateAnimationEntryTests: XCTestCase {
    func testSchematicPanelsHaveNoRoomPlaybackBeforeOrAfterSelectingAnEntity() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:cow")
        defer { fixture.remove() }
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
        let bounds = projections.requestedBounds
        let maps = host(WorkspaceMaps(session: session, height: 600), height: 600)
        let inspector = host(WorkspaceInspector(session: session, editing: editing, height: 480), height: 480)
        XCTAssertNil(editing.selectedEntity)
        for view in [maps, inspector] {
            await waitForLayout(view)
            assertNoRoomPlayback(view)
        }
        let content = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        let expected = try XCTUnwrap(WorldEntity.read(.list(type: 10, content.entities ?? [])).first)
        session.selectMapEntity(MapEntity(name: expected.id, position: try EntityTree.block(expected.data), entity: expected))
        await editing.waitForSelection()
        for view in [maps, inspector] {
            await waitForLayout(view)
            assertNoRoomPlayback(view)
        }
        XCTAssertEqual(editing.selectedEntity?.data, expected.data)
        XCTAssertEqual(projections.requestedBounds, bounds)
        let localHistory = await editing.document.history()
        XCTAssertTrue(localHistory.entries.isEmpty)
        let afterRevision = await source.document.revision
        let afterHistory = await source.document.history()
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }

    func testPlaybackWithoutAnEntityTargetCannotAnimateTheSchematic() async throws {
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
        let before = await editing.document.snapshot().stateDigest
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(ModelPlayback.clips(entity: nil, animationReady: true, reduceMotion: false), [.still])
        session.modelPlayback.select(.idle, at: 0)
        XCTAssertFalse(session.modelPlayback.isAnimating(in: editing, at: 1))
        let viewport = MetalViewport(session: session)
        let frame = viewport.sceneFrame(
            texture: try SceneCapture.texture(in: session),
            camera: CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
        XCTAssertFalse(frame.animatedEntities)
        XCTAssertNil(frame.animatedEntity)
        session.selectModelClip(.idle)
        await session.modelPlayback.preparation.wait()
        XCTAssertEqual(session.modelPlayback.clip, .still)
        let after = await editing.document.snapshot().stateDigest
        XCTAssertEqual(after, before)
        let localHistory = await editing.document.history()
        XCTAssertTrue(localHistory.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }

    private func host(_ view: some View, height: CGFloat) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view.font(Appearance.body).foregroundStyle(Appearance.ink).hoverHints()))
        host.frame = CGRect(x: 0, y: 0, width: 320, height: height)
        return host
    }

    private func assertNoRoomPlayback(_ view: NSView, file: StaticString = #filePath, line: UInt = #line) {
        let descendants = descendants(view)
        let hints = descendants.compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
        for prefix in ["Animations\n", "Animation\n", "Play animation\n", "Pause animation\n"] {
            XCTAssertFalse(hints.contains { $0.hasPrefix(prefix) }, prefix, file: file, line: line)
        }
        XCTAssertFalse(descendants.compactMap { $0 as? NSPopUpButton }.contains { $0.itemTitles.first == "Still" }, file: file, line: line)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
