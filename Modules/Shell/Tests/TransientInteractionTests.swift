import AppKit
import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class TransientInteractionTests: XCTestCase {
    func testEscapeAndRightClickCancelTheGestureBeforeClosingLightingAndIgnoreLateRelease() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let view = MetalViewport(session: session)
        view.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        view.gizmo.frame = view.bounds
        editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        session.startSelecting()
        session.input.active = true
        let camera = CameraSnapshot(position: SIMD3(12, 20, -15), forward: simd_normalize(SIMD3<Float>(-8, -16, 19)), aspect: 10 / 7, inputAt: nil)
        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        for rightClick in [false, true] {
            await editing.rotationWork.wait()
            view.updateGizmo(camera: camera)
            view.gizmo.selectAxis(.y)
            let turn = try XCTUnwrap(view.gizmo.quarterTurns.first, "right click: \(rightClick), axes: \(editing.rotationAxes)")
            view.gizmo.mouseDown(with: try mouse(.leftMouseDown, point: turn.point))
            XCTAssertTrue(view.gizmo.isDragging)
            session.lightingShown = true
            if rightClick {
                view.rightMouseDown(with: try mouse(.rightMouseDown, point: turn.point))
            } else {
                XCTAssertTrue(view.handleWorkspaceKey(with: escape))
            }
            XCTAssertFalse(view.gizmo.isDragging)
            XCTAssertTrue(session.lightingShown)
            view.gizmo.mouseUp(with: try mouse(.leftMouseUp, point: turn.point))
            await editing.blockTransform.waitUntilIdle()
            XCTAssertNil(editing.preview)
            XCTAssertFalse(session.input.rightButtonHeld)
            let status = await editing.document.status()
            XCTAssertFalse(status.canUndo)
        }
        session.entityTransform.pickingLookTarget = true
        XCTAssertTrue(view.handleWorkspaceKey(with: escape))
        XCTAssertFalse(session.entityTransform.pickingLookTarget)
        XCTAssertTrue(session.lightingShown)
        await session.shutdown()
    }

    private func mouse(_ type: NSEvent.EventType, point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
}
