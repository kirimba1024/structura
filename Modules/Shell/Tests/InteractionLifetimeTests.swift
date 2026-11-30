import AppKit
import Editing
import MapsCore
import Meshing
import Metal
import Rendering
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class InteractionLifetimeTests: XCTestCase {
    func testEscapeReachesTheFocusedFieldBeforeTheWorkspace() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        session.openDataEditor()
        await editing.waitForAction()
        let viewport = MetalViewport(session: session)
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 10, windowNumber: 0, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: ViewportKey.escape))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: event, editingText: true))
        XCTAssertNotNil(session.dataEditor)
        session.escapeWorkspace()
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(session.sheet)
        await session.shutdown()
    }

    func testFocusLossFreezesTheShownBlockPreviewAndRejectsQueuedImmediateMotion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let shown = BlockPosition(x: 8, y: 1, z: 5)
        editing.choose(source, extending: false)
        editing.blockTransform.move(shown, in: editing)
        await editing.blockTransform.waitUntilIdle()
        editing.brushModel.applyImmediately = true
        editing.blockTransform.move(.init(x: 20, y: 1, z: 5), in: editing)
        editing.blockTransform.finish(in: editing)
        session.releaseInput()
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.origin, shown)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower, shown)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(source.column)
        XCTAssertEqual(restored?.blockEntities.first?.position, source)
        await session.shutdown()
    }

    func testCancelledGizmoCannotMoveOrAcceptOnALateMouseUp() throws {
        let gizmo = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(position: SIMD3(0, 0, -10), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        gizmo.update(camera: camera, selection: BlockSelection(.zero, .zero))
        var moves = 0
        var finishes = 0
        var starts = 0
        gizmo.move = { _, _ in moves += 1 }
        gizmo.finished = { finishes += 1 }
        gizmo.started = { starts += 1 }
        let handle = try XCTUnwrap(gizmo.handles.first)
        let start = CGPoint(x: (handle.start.x + handle.end.x) / 2, y: (handle.start.y + handle.end.y) / 2)
        func event(_ type: NSEvent.EventType, _ distance: Double) throws -> NSEvent {
            let point = CGPoint(x: start.x + (handle.end.x - handle.start.x) * distance, y: start.y + (handle.end.y - handle.start.y) * distance)
            return try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        }
        gizmo.mouseDown(with: try event(.leftMouseDown, 0))
        gizmo.mouseDragged(with: try event(.leftMouseDragged, 1))
        XCTAssertEqual(moves, 1)
        gizmo.cancelGesture()
        gizmo.mouseUp(with: try event(.leftMouseUp, 2))
        XCTAssertEqual(moves, 1)
        XCTAssertEqual(finishes, 0)
        gizmo.mouseDown(with: try event(.leftMouseDown, 0))
        gizmo.mouseUp(with: try event(.leftMouseUp, 1))
        XCTAssertEqual(moves, 2)
        XCTAssertEqual(finishes, 1)
        XCTAssertEqual(starts, 2)
    }

    func testQuitAndContinueKeepPasteAndItsShownGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        let ray = BlockRay(origin: SIMD3(8.5, 7, 5.5), direction: SIMD3(0, -1, 0))
        editing.trackPlacement(ray)
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        let shown = try XCTUnwrap(editing.placement.hint)
        session.exit.request()
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(editing.placement.hint?.extent, shown.extent)
        session.exit.continueEditing()
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(editing.placement.hint?.extent, shown.extent)
        editing.brushModel.applyImmediately = true
        editing.stamp(ray)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.blockEntities.count, 1)
        await session.shutdown()
    }

    func testExitReviewKeepsAPinnedCopyAndApplyReturnsToTheSameBrush() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        session.setApplyImmediately(false)
        editing.select(BlockSelection(.init(x: 5, y: 1, z: 5), .init(x: 5, y: 1, z: 5)))
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        let ray = fixture.ray(12.5)
        XCTAssertTrue(editing.beginStructureStroke(ray))
        editing.releaseStructureStroke(ray)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        await editing.previewWork.wait()
        let pinned = try XCTUnwrap(editing.preview?.placement, editing.previewDetail)
        XCTAssertTrue(editing.placement.pinnedCopy)
        session.exit.request()
        XCTAssertTrue(editing.placement.pinnedCopy)
        XCTAssertEqual(editing.preview?.placement?.origin, pinned.origin)
        session.exit.continueEditing()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.placement.pinnedCopy)
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.map(\.label), ["Paste"])
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testFailedSaveAndQuitKeepsTheGPUPreviewAndUndoAfterContinue() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        for _ in 0..<400 where session.progress < 1 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(session.progress, 1)
        await session.coordinator?.finish()
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: UUID())
        await editing.refreshStatus()
        let accepted = try XCTUnwrap(editing.statusModel.history.entries.first { editing.editHistory.worldCommand($0) != nil })
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.blockTransform.move(.init(x: 8, y: 1, z: 5), in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        let before = try await pixels(session)
        XCTAssertGreaterThan(Set(before).count, 4)
        let lease = try SaveLease(document: fixture.file, isWorld: false)
        session.exit.request()
        session.exit.saveFiles()
        for _ in 0..<400 where session.exit.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(session.exit.busy)
        XCTAssertFalse(session.exit.error.isEmpty)
        XCTAssertEqual(terminations, 0)
        XCTAssertNotNil(editing.preview)
        let after = try await pixels(session)
        XCTAssertTrue(after == before, "Failed Save must preserve the shown preview pixels")
        lease.release()
        session.exit.continueEditing()
        await editing.previewWork.wait()
        editing.cancel()
        await editing.previewWork.wait()
        let cancelled = try await pixels(session)
        XCTAssertTrue(cancelled != before, "Cancel must change the preview pixels")
        editing.restoreHistory(to: accepted.index - 1)
        await editing.waitForAction()
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        await session.shutdown()
    }

    func testToolsCannotReactivateSceneInputAndRetirementStopsPreviewWork() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        XCTAssertTrue(session.acceptsSceneInput)
        session.openTools(.changedFiles)
        XCTAssertFalse(session.acceptsSceneInput)
        session.closeTools()
        XCTAssertTrue(session.acceptsSceneInput)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.blockTransform.move(.init(x: 8, y: 1, z: 5), in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        editing.retire()
        XCTAssertFalse(editing.previewWork.running)
        await session.shutdown()
    }

    private func pixels(_ session: DocumentSession) async throws -> [UInt8] {
        let texture = try SceneCapture.texture(in: session)
        let eye = SIMD3<Double>(6, 5, -3)
        let forward = simd_normalize(SIMD3<Float>(6, 2, 5) - SIMD3<Float>(eye))
        var view = ViewOptions()
        view.animatedTextures = false
        let frame = DrawableFrame(
            texture: texture, camera: CameraSnapshot(position: eye, forward: forward, aspect: 1.6, inputAt: nil), selection: session.editing?.overlay,
            view: view)
        return try await SceneCapture.pixels(frame, in: session)
    }
}
