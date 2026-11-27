import AppKit
import Editing
import Meshing
import PixelUI
import Rendering
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class UsabilityRegressionTests: XCTestCase {
    func testEscapeCancelsAnActiveGizmoPreviewWithoutLeavingIsolateOrAcceptingLateMouseUp() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 4, y: 3, z: 4)))
        let bytes = try Data(contentsOf: fixture.file)
        let sourceCamera = AsyncTestCheckpoint(parent.cameraPresentation)
        let sourceSelection = source.selection
        let sourceRevision = await source.document.revision
        let sourceHistory = await source.document.history()
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let session = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        XCTAssertFalse(session === parent)
        XCTAssertFalse(editing.document === source.document)
        XCTAssertEqual(editing.selection, BlockSelection(.zero, .init(x: 3, y: 3, z: 3)))
        let revision = await editing.document.revision
        session.input.active = true
        session.input.prefersLook = false
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        viewport.layout()
        let camera = CameraSnapshot(position: SIMD3(10, 12, -12), forward: SIMD3(-0.4, -0.5, 0.7681146), aspect: 10 / 7, inputAt: nil)
        viewport.updateGizmo(camera: camera)
        let handle = try XCTUnwrap(viewport.gizmo.handles.first)
        let start = handle.end
        let end = CGPoint(x: start.x + (handle.end.x - handle.start.x) * 2, y: start.y + (handle.end.y - handle.start.y) * 2)
        let down = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: start, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 0))
        let move = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDragged, location: end, modifierFlags: [], timestamp: 2, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 0))
        let up = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: end, modifierFlags: [], timestamp: 4, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        viewport.gizmo.mouseDown(with: down)
        viewport.gizmo.mouseDragged(with: move)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        viewport.updateGizmo(camera: camera)
        XCTAssertEqual(viewport.gizmo.projection?.center, editing.presentedPreview?.pivot)
        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 3, windowNumber: 0, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: ViewportKey.escape))
        XCTAssertTrue(viewport.handleWorkspaceKey(with: escape))
        viewport.gizmo.mouseUp(with: up)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNotNil(session.editing?.isolation)
        XCTAssertTrue(parent.workshop.activeEditor === session)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let unchangedRevision = await editing.document.revision
        let unchangedSourceRevision = await source.document.revision
        let unchangedSourceHistory = await source.document.history()
        XCTAssertEqual(unchangedRevision, revision)
        XCTAssertEqual(unchangedSourceRevision, sourceRevision)
        XCTAssertEqual(unchangedSourceHistory, sourceHistory)
        XCTAssertEqual(source.selection, sourceSelection)
        XCTAssertFalse(source.statusModel.isDirty)
        XCTAssertEqual(parent.cameraPresentation, sourceCamera.value)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }
    func testSaveIsEnabledOnlyUntilTheCurrentHistoryStateIsSaved() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        let source = try Data(contentsOf: fixture.file)
        let change = try await editing.document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await editing.changed(change)
        await editing.refreshStatus()
        XCTAssertTrue(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        try await editing.saveAccepted()
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing), "All changes are saved")
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(EditorCommand.save.enabled(in: editing))
        editing.redo()
        await editing.waitForAction()
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        await fixture.session.shutdown()
    }

    func testEscapeClosesLightingBeforeChangingSelectionOrLeavingIsolate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let source = try XCTUnwrap(parent.editing)
        source.select(BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        let bytes = try Data(contentsOf: fixture.file)
        let sourceCamera = AsyncTestCheckpoint(parent.cameraPresentation)
        let sourceSelection = source.selection
        let sourceRevision = await source.document.revision
        let sourceHistory = await source.document.history()
        parent.startSelecting()
        parent.isolateSelection()
        await parent.workshop.waitUntilReady()
        let session = try XCTUnwrap(parent.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        XCTAssertFalse(session === parent)
        XCTAssertFalse(editing.document === source.document)
        let selection = editing.selection
        session.lightingShown = true
        session.escapeWorkspace()
        XCTAssertFalse(session.lightingShown)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertNotNil(session.editing?.isolation)
        XCTAssertTrue(parent.workshop.activeEditor === session)
        session.escapeWorkspace()
        XCTAssertNil(parent.workshop.activeEditor)
        XCTAssertTrue(parent.workshop.editor === session)
        XCTAssertEqual(source.selection, sourceSelection)
        let unchangedRevision = await source.document.revision
        let unchangedHistory = await source.document.history()
        XCTAssertEqual(unchangedRevision, sourceRevision)
        XCTAssertEqual(unchangedHistory, sourceHistory)
        XCTAssertFalse(source.statusModel.isDirty)
        XCTAssertEqual(parent.cameraPresentation, sourceCamera.value)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await parent.shutdown()
    }

    func testResizingDoesNotWriteBlocksOrAddUndoAndPlainSelectionStillWorks() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let original = try XCTUnwrap(fixture.session.editing)
        let source = try Data(contentsOf: fixture.file)
        original.choose(.init(x: 1, y: 1, z: 1), extending: false)
        original.choose(.init(x: 4, y: 3, z: 5), extending: true)
        let sourceSelection = original.selection
        let camera = AsyncTestCheckpoint(fixture.session.cameraPresentation)
        let sourceRevision = await original.document.revision
        let sourceHistory = await original.document.history()
        fixture.session.isolateSelection()
        await fixture.session.workshop.waitUntilReady()
        let child = try XCTUnwrap(fixture.session.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let bounds = editing.documentBounds
        XCTAssertFalse(child === fixture.session)
        XCTAssertFalse(editing.document === original.document)
        XCTAssertEqual(bounds, BlockSelection(.zero, .init(x: 3, y: 2, z: 4)))
        let resized = SelectionResize(a: try XCTUnwrap(editing.cornerA), b: try XCTUnwrap(editing.cornerB), grip: .init(1, 0, -1)).resized(by: SIMD3(3, 0, -2))
        editing.resizeSelection(a: resized.a, b: resized.b)
        XCTAssertEqual(editing.selection, BlockSelection(.init(x: 0, y: 0, z: -2), .init(x: 6, y: 2, z: 4)))
        XCTAssertEqual(editing.documentBounds, bounds)
        XCTAssertEqual(original.selection, sourceSelection)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        editing.choose(.init(x: 2, y: 2, z: 2), extending: false)
        XCTAssertEqual(editing.selection, BlockSelection(.init(x: 2, y: 2, z: 2), .init(x: 2, y: 2, z: 2)))
        let unchangedRevision = await original.document.revision
        let unchangedHistory = await original.document.history()
        XCTAssertEqual(unchangedRevision, sourceRevision)
        XCTAssertEqual(unchangedHistory, sourceHistory)
        XCTAssertEqual(original.selection, sourceSelection)
        XCTAssertFalse(original.statusModel.isDirty)
        XCTAssertEqual(fixture.session.cameraPresentation, camera.value)
        XCTAssertTrue(fixture.session.workshop.activeEditor === child)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await fixture.session.shutdown()
    }

    func testPauseIconUpdatesInTheExistingInspectorFragmentWithoutRecreatingIt() async throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.zero, extending: false)
        let projections = editing.projections
        projections.shown = true
        await projections.waitUntilIdle()
        XCTAssertNotNil(projections.model)
        projections.mode = .model
        projections.rotationPaused = false
        let host = NSHostingView(
            rootView: ProjectionPanel(projections: projections, session: session, allowsExpansion: false).controls
                .buttonStyle(PixelButtonStyle()).font(Appearance.body).foregroundStyle(Appearance.ink).frame(width: 100, height: 40).background(
                    Appearance.paper))
        host.frame = CGRect(x: 0, y: 0, width: 100, height: 40)
        await waitForLayout(host)
        let playing = try pixels(host)
        projections.rotationPaused = true
        await waitForLayout(host, until: { $0.representation(using: .png, properties: [:]).map { $0 != playing } ?? false })
        let paused = try pixels(host)
        XCTAssertNotEqual(paused, playing)
        projections.rotationPaused = false
        await waitForLayout(host, until: { $0.representation(using: .png, properties: [:]) == playing })
        XCTAssertEqual(try pixels(host), playing)
        await session.shutdown()
        await fixture.session.shutdown()
    }

    private func pixels<V: View>(_ host: NSHostingView<V>) throws -> Data {
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
