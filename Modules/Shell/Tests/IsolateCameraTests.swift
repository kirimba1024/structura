import AppKit
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class IsolateCameraTests: XCTestCase {
    func testReleasedResizeHandleDoesNotConsumeTheNextOrbitPress() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 8, y: 0, z: 2), .init(x: 10, y: 2, z: 4))
        editing.select(selection)
        editing.isolation = selection
        session.input.prefersLook = false
        session.camera.position = SIMD3(20, 12, -10)
        session.camera.yaw = 135
        session.camera.pitch = 30
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        viewport.layout()
        let center = (selection.lower.vector + selection.upper.vector + 1) / 2
        viewport.updateGizmo(
            camera: CameraSnapshot(
                position: session.camera.position, forward: simd_normalize(SIMD3<Float>(center - session.camera.position)), aspect: 1.6, inputAt: nil))
        let handle = try XCTUnwrap(viewport.selectionHandles.handles.first)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: handle.point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 0))
        }
        viewport.selectionHandles.mouseDown(with: try event(.leftMouseDown))
        viewport.selectionHandles.mouseUp(with: try event(.leftMouseUp))
        XCTAssertNotNil(viewport.selectionHandles.active)
        XCTAssertFalse(viewport.selectionHandles.isDragging)
        viewport.rightMouseDown(with: try event(.rightMouseDown))
        XCTAssertTrue(session.input.rightButtonHeld)
        XCTAssertNil(viewport.selectionHandles.active)
        let distance = simd_length(session.camera.position - center)
        let position = session.camera.position
        session.queueCameraTurn(dx: 30, dy: 10, time: 2)
        session.flushCameraTurn()
        XCTAssertNotEqual(session.camera.position, position)
        XCTAssertEqual(simd_length(session.camera.position - center), distance, accuracy: 0.001)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertNil(editing.preview)
        viewport.rightMouseUp(with: try event(.rightMouseUp))
        await session.shutdown()
    }
}
