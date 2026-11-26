import AppKit
import Document
import Foundation
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Editing
@testable import Shell

@MainActor final class BusySceneControlsTests: XCTestCase {
    func testSelectionGizmoHandlesAndLabelsFollowResizeAndCameraWhilePreparationIsHeld() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let sourceBytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let began = expectation(description: "Real editing preparation is held")
        let gate = BusySceneControlsGate(began)
        let editing = try XCTUnwrap(session.editing)
        do {
            session.choosePointerTool(.select)
            session.startSelecting()
            session.input.active = true
            session.input.prefersLook = false
            editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
            session.revealSidePanels()
            let selection = editing.selectionRequest
            let revision = editing.documentRevision
            XCTAssertTrue(session.cursorMode)
            XCTAssertTrue(session.canManipulateScene)
            let view = MetalViewport(session: session)
            view.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
            view.layout()
            let gizmo = view.gizmo
            let handles = view.selectionHandles
            let labels = view.cornerLabels
            let center = SIMD3<Double>(4, 2, 4)
            func camera(_ eye: SIMD3<Double>) -> CameraSnapshot {
                CameraSnapshot(
                    position: eye, forward: simd_normalize(SIMD3<Float>(center - eye)), aspect: Float(view.bounds.width / view.bounds.height), inputAt: nil)
            }
            let initial = camera(SIMD3(14, 14, -16))
            view.updateGizmo(camera: initial)
            XCTAssertFalse(handles.handles.isEmpty)
            XCTAssertEqual(gizmo.projection?.bounds.width, 1000)
            XCTAssertFalse(labels.controlRects.isEmpty)
            XCTAssertFalse(gizmo.handles.compactMap(\.expansion).isEmpty)
            let before = snapshot(view)
            editing.operations.start(kind: .preparation, work: { _, _ in await gate.wait() }) { _ in }
            await fulfillment(of: [began], timeout: 5)
            XCTAssertTrue(editing.busy)
            XCTAssertTrue(editing.operations.preparing)
            view.frame = CGRect(x: 0, y: 0, width: 1400, height: 700)
            view.layout()
            let resized = camera(initial.position)
            view.updateGizmo(camera: resized)
            let duringResize = snapshot(view)
            XCTAssertNotEqual(duringResize, before)
            XCTAssertFalse(handles.handles.isEmpty)
            XCTAssertEqual(gizmo.projection?.bounds.width, 1400)
            XCTAssertEqual(gizmo.projection?.camera.aspect, 2)
            XCTAssertNotEqual(duringResize.labels, before.labels)
            XCTAssertNotEqual(duringResize.resize, before.resize)
            XCTAssertFalse(duringResize.expansion.isEmpty)
            let turned = camera(SIMD3(16, 12, -12))
            view.updateGizmo(camera: turned)
            let duringTurn = snapshot(view)
            XCTAssertNotEqual(duringTurn.resize, duringResize.resize)
            XCTAssertEqual(gizmo.projection?.camera.position, turned.position)
            XCTAssertEqual(gizmo.projection?.camera.forward, turned.forward)
            XCTAssertNotEqual(duringTurn.labels, duringResize.labels)
            let target = PlacementGizmo.Target(document: ObjectIdentifier(editing), selection: editing.selectionModel.targetVersion, player: nil)
            XCTAssertEqual(gizmo.acceptsTarget?(target), false)
            let a = try XCTUnwrap(editing.cornerA)
            let b = try XCTUnwrap(editing.cornerB)
            XCTAssertEqual(handles.acceptsSelection?(target, a, b), false)
            var gizmoStarts = 0
            var resizeStarts = 0
            gizmo.started = { gizmoStarts += 1 }
            handles.started = { resizeStarts += 1 }
            if let handle = gizmo.handles.first { gizmo.mouseDown(with: try event(handle.end)) }
            let resize = try XCTUnwrap(handles.handles.first { handles.hitTest($0.point) === handles })
            handles.mouseDown(with: try event(resize.point))
            XCTAssertEqual(gizmoStarts, 0)
            XCTAssertEqual(resizeStarts, 0)
            XCTAssertFalse(gizmo.isDragging)
            XCTAssertFalse(handles.isDragging)
            XCTAssertEqual(editing.selectionRequest, selection)
            XCTAssertNil(editing.preview)
            await gate.release()
            await editing.operations.waitForAction()
            XCTAssertFalse(editing.busy)
            view.updateGizmo(camera: turned)
            XCTAssertEqual(snapshot(view), duringTurn, "Finishing preparation caused a recovery jump")
            XCTAssertEqual(handles.acceptsSelection?(target, a, b), true)
            XCTAssertEqual(gizmo.acceptsTarget?(target), true)
            let handle = try XCTUnwrap(gizmo.handles.first)
            gizmo.mouseDown(with: try event(handle.end))
            XCTAssertEqual(gizmoStarts, 1, "The busy gesture control did not target a real handle")
            gizmo.cancelGesture()
            handles.mouseDown(with: try event(resize.point))
            XCTAssertEqual(resizeStarts, 1, "The busy resize control did not target a real handle")
            handles.cancelGesture()
            XCTAssertEqual(editing.documentRevision, revision)
            XCTAssertEqual(editing.selectionRequest, selection)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertFalse(editing.statusModel.isDirty)
        } catch {
            await gate.release()
            await editing.operations.waitForAction()
            await session.shutdown()
            throw error
        }
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: fixture.file), sourceBytes)
    }

    private struct Projection: Equatable {
        let bounds: CGRect?
        let move: [CGPoint]
        let expansion: [CGPoint]
        let resize: [CGPoint]
        let labels: [CGRect]
    }

    private func snapshot(_ view: MetalViewport) -> Projection {
        Projection(
            bounds: view.gizmo.projection?.bounds, move: view.gizmo.handles.map(\.end), expansion: view.gizmo.handles.compactMap(\.expansion),
            resize: view.selectionHandles.handles.map(\.point), labels: view.cornerLabels.controlRects)
    }

    private func event(_ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
    }
}

private actor BusySceneControlsGate {
    private let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    init(_ began: XCTestExpectation) { self.began = began }

    func wait() async {
        guard !released else { return }
        began.fulfill()
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
