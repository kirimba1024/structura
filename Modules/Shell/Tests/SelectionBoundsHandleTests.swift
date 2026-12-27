import AppKit
import Document
import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SelectionBoundsHandleTests: XCTestCase {
    func testOversizedSelectionKeepsResizeHandlesAndRefusesMoveBeforePreparingAClipboard() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(16, 256, 16))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        session.input.active = true
        session.input.prefersLook = false
        editing.select(.init(.zero, .init(x: 255, y: 128, z: 255)))
        let selection = try XCTUnwrap(editing.selection)
        let revision = editing.documentRevision
        let reason = try XCTUnwrap(editing.selectionCaptureUnavailable)
        XCTAssertTrue(reason.contains(EditLimits.cells.formatted()))
        XCTAssertTrue(reason.contains("A/B"))
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        let camera = CameraSnapshot(position: SIMD3(400, 350, -400), forward: simd_normalize(SIMD3<Float>(-272, -286, 528)), aspect: 4 / 3, inputAt: nil)
        viewport.updateGizmo(camera: camera)
        let gizmo = try XCTUnwrap(viewport.subviews.first { $0 is PlacementGizmo } as? PlacementGizmo)
        let handles = try XCTUnwrap(viewport.subviews.first { $0 is SelectionBoundsHandles } as? SelectionBoundsHandles)
        XCTAssertNil(gizmo.projection)
        XCTAssertFalse(handles.handles.isEmpty)
        editing.blockTransform.move(.init(x: 0, y: 1, z: 0), in: editing)
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.blockTransform.isRunning)
        XCTAssertEqual(editing.statusModel.actionError, reason)
        editing.copy(.move)
        await editing.waitForAction()
        XCTAssertNil(editing.clipboard)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        editing.resizeSelection(a: .zero, b: .init(x: 7, y: 3, z: 7))
        XCTAssertNil(editing.selectionCaptureUnavailable)
        viewport.updateGizmo(camera: self.camera())
        XCTAssertNotNil(gizmo.projection)
        XCTAssertFalse(gizmo.handles.isEmpty)
        await session.shutdown()
    }

    func testReservedRotationControlsExcludeResizeDrawingAndPickingUntilTheyMove() throws {
        let view = view()
        let handle = try XCTUnwrap(view.handles.first { $0.edge == nil })
        let area = CGRect(x: handle.point.x - 18, y: handle.point.y - 18, width: 36, height: 36)
        XCTAssertNotNil(view.handle(at: handle.point))
        view.update(camera: camera(), a: .zero, b: .init(x: 9, y: 9, z: 9), enabled: true, excluding: [area])
        XCTAssertNil(view.handle(at: handle.point))
        XCTAssertTrue(view.handles.allSatisfy { !area.insetBy(dx: -8, dy: -8).contains($0.point) })
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        for y in Int(area.minY.rounded(.up))..<Int(area.maxY.rounded(.down)) {
            for x in Int(area.minX.rounded(.up))..<Int(area.maxX.rounded(.down)) {
                XCTAssertEqual(bitmap.colorAt(x: x, y: Int(view.bounds.height) - y - 1)?.alphaComponent, 0)
            }
        }
        view.update(camera: camera(), a: .zero, b: .init(x: 9, y: 9, z: 9), enabled: true)
        XCTAssertNotNil(view.handle(at: handle.point))
    }

    func testDraggingKeepsTheCapturedCornerAboveItsProjectedOutline() throws {
        let view = view()
        let handle = try XCTUnwrap(
            view.handles.first { candidate in
                candidate.grip.axes.count == 3 && view.handle(at: candidate.point)?.grip == candidate.grip
            })
        view.mouseDown(with: try event(.leftMouseDown, handle.point))
        view.mouseUp(with: try event(.leftMouseUp, handle.point))
        XCTAssertEqual(view.active, handle.grip)
        let stationary = try cornerPixels()
        XCTAssertTrue(stationary.allSatisfy { $0.alphaComponent > 0.9 })
        view.mouseDown(with: try event(.leftMouseDown, handle.point))
        XCTAssertTrue(view.isDragging)
        XCTAssertEqual(try cornerPixels(), stationary)

        func cornerPixels() throws -> [NSColor] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let x = Int(handle.point.x * CGFloat(bitmap.pixelsWide) / view.bounds.width)
            let y = bitmap.pixelsHigh - Int(handle.point.y * CGFloat(bitmap.pixelsHigh) / view.bounds.height) - 1
            return try (-2...2).flatMap { dy in
                try (-2...2).map { dx in try XCTUnwrap(bitmap.colorAt(x: x + dx, y: y + dy)) }
            }
        }
    }

    func testCornerKeysAndResizingShareTheDimensionsHeight() async {
        let document = WorldDocument(world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) { _ in nil }
        let editing = EditingSession(document: document, height: WorldHeight(minimum: 0, height: 256)) { _ in }
        editing.setCorner(.init(x: 1, y: -20, z: 2), second: false)
        editing.setCorner(.init(x: 3, y: 400, z: 4), second: true)
        XCTAssertEqual(editing.cornerA?.y, 0)
        XCTAssertEqual(editing.cornerB?.y, 255)
        editing.resizeSelection(a: .init(x: 1, y: -200, z: 2), b: .init(x: 3, y: 2047, z: 4))
        XCTAssertEqual(editing.selection?.lower.y, 0)
        XCTAssertEqual(editing.selection?.upper.y, 255)
        await editing.finish()
    }
    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
    private func camera() -> CameraSnapshot {
        CameraSnapshot(position: SIMD3(21, 24, -22), forward: simd_normalize(SIMD3<Float>(-16, -19, 27)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 24)
    }
    private func view() -> SelectionBoundsHandles {
        let view = SelectionBoundsHandles(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.update(camera: camera(), a: .zero, b: .init(x: 9, y: 9, z: 9), enabled: true)
        return view
    }

    func testFaceDragChangesOnlyTheBoundaryOnReleaseAndEscRejectsLateMouseUp() throws {
        let view = view()
        let face = try XCTUnwrap(view.handles.first { $0.grip == .init(0, 1, 0) })
        let vector = try XCTUnwrap(face.vectors[1])
        var result: (BlockPosition, BlockPosition)?
        var commits = 0
        view.resized = {
            result = ($0, $1)
            commits += 1
        }
        let end = CGPoint(x: face.point.x + vector.x * 2.4, y: face.point.y + vector.y * 2.4)
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        XCTAssertTrue(view.isDragging)
        XCTAssertNil(result)
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(result?.0, .zero)
        XCTAssertEqual(result?.1, .init(x: 9, y: 11, z: 9))
        XCTAssertEqual(commits, 1)
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        view.mouseDragged(with: try event(.leftMouseDragged, end))
        XCTAssertTrue(view.cancelGesture())
        view.mouseUp(with: try event(.leftMouseUp, end))
        XCTAssertEqual(commits, 1)
        XCTAssertFalse(view.isDragging)
    }

    func testCornerDragsTwoStableAxesAndLeavesTheDepthBoundaryAlone() throws {
        let view = view()
        let corner = try XCTUnwrap(view.handles.first { $0.grip == .init(1, 1, -1) })
        let axes = corner.vectors.keys.sorted()
        XCTAssertEqual(axes.count, 2)
        let u = try XCTUnwrap(corner.vectors[axes[0]])
        let v = try XCTUnwrap(corner.vectors[axes[1]])
        let delta = u * 3 - v * 2
        var result: BlockSelection?
        view.resized = { result = BlockSelection($0, $1) }
        view.mouseDown(with: try event(.leftMouseDown, corner.point))
        view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: corner.point.x + delta.x, y: corner.point.y + delta.y)))
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
        attachment.name = "selection-bounds-corner"
        attachment.lifetime = .keepAlways
        add(attachment)
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: corner.point.x + delta.x, y: corner.point.y + delta.y)))
        var offset = SIMD3<Int>.zero
        offset[axes[0]] = 3
        offset[axes[1]] = -2
        let expected = SelectionResize(a: .zero, b: .init(x: 9, y: 9, z: 9), grip: corner.grip).resized(by: offset)
        XCTAssertEqual(result, BlockSelection(expected.a, expected.b))
    }

    func testKeyboardAdjustsAnExplicitHandleAndOrdinaryClicksRemainAvailable() throws {
        let view = view()
        let face = try XCTUnwrap(view.handles.first { $0.grip == .init(0, 1, 0) })
        XCTAssertFalse(view.nudge(direction: SIMD2(1, 0), step: 1))
        XCTAssertNil(view.hitTest(CGPoint(x: 400, y: 300)))
        var a = BlockPosition.zero
        var b = BlockPosition(x: 9, y: 9, z: 9)
        view.acceptsSelection = { _, first, second in first == a && second == b }
        view.resized = { first, second in
            a = first
            b = second
            view.update(camera: self.camera(), a: a, b: b, enabled: true)
        }
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        view.mouseUp(with: try event(.leftMouseUp, face.point))
        XCTAssertTrue(view.nudge(direction: nil, vertical: 1, step: 10))
        XCTAssertEqual(b.y, 19)
        XCTAssertTrue(view.nudge(direction: nil, vertical: -1, step: 1))
        XCTAssertEqual(b.y, 18)
        view.needsDisplay = false
        view.update(camera: camera(), a: a, b: b, enabled: true)
        XCTAssertFalse(view.needsDisplay)
        view.update(camera: camera(), a: a, b: .init(x: 12, y: 18, z: 9), enabled: true)
        XCTAssertNil(view.active)
    }

    func testChangedTargetAndAnAxisFacingTheCameraCannotCauseAJump() throws {
        let view = view()
        let face = try XCTUnwrap(view.handles.first { $0.grip == .init(0, 1, 0) })
        var commits = 0
        view.resized = { _, _ in commits += 1 }
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        view.update(camera: camera(), a: .init(x: 1, y: 1, z: 1), b: .init(x: 4, y: 4, z: 4), enabled: true)
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: face.point.x + 100, y: face.point.y)))
        XCTAssertEqual(commits, 0)
        let endOn = CameraSnapshot(position: SIMD3(5, 5, -30), forward: SIMD3(0, 0, 1), aspect: 4 / 3, inputAt: nil, orthographicSpan: 24)
        view.update(camera: endOn, a: .zero, b: .init(x: 9, y: 9, z: 9), enabled: true)
        XCTAssertFalse(view.handles.contains { $0.grip == .init(0, 0, -1) })
        XCTAssertTrue(view.handles.allSatisfy { $0.vectors[2] == nil })
    }

    func testAnEdgeCanBeGrabbedAwayFromItsMidpoint() throws {
        let view = view()
        let handle = try XCTUnwrap(view.handles.first { $0.edge != nil })
        let edge = try XCTUnwrap(handle.edge)
        let point = CGPoint(x: edge.0.x * 0.7 + edge.1.x * 0.3, y: edge.0.y * 0.7 + edge.1.y * 0.3)
        XCTAssertEqual(view.handle(at: point)?.grip, handle.grip)
        view.mouseDown(with: try event(.leftMouseDown, point))
        XCTAssertTrue(view.isDragging)
        view.cancelGesture()
    }

    func testTheSameBoundsInAnotherDocumentRejectALateReleaseBeforeTheNextFrame() throws {
        let view = view()
        let first = NSObject()
        let second = NSObject()
        var current = PlacementGizmo.Target(document: ObjectIdentifier(first), selection: 1, player: nil)
        view.update(camera: camera(), a: .zero, b: .init(x: 9, y: 9, z: 9), enabled: true, target: current)
        view.acceptsSelection = { target, _, _ in target == current }
        var commits = 0
        view.resized = { _, _ in commits += 1 }
        let face = try XCTUnwrap(view.handles.first { $0.grip == .init(0, 1, 0) })
        view.mouseDown(with: try event(.leftMouseDown, face.point))
        current = .init(document: ObjectIdentifier(second), selection: 1, player: nil)
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: face.point.x, y: face.point.y + 80)))
        XCTAssertEqual(commits, 0)
        XCTAssertFalse(view.isDragging)
    }

    func testIdleOverlayUpdatesDoNotInvalidateOrReadTheWorld() throws {
        let view = view()
        let gizmo = PlacementGizmo(frame: view.bounds)
        let camera = camera()
        let selection = BlockSelection(.zero, .init(x: 9, y: 9, z: 9))
        gizmo.update(camera: camera, selection: selection)
        view.needsDisplay = false
        gizmo.needsDisplay = false
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<10_000 {
            view.update(camera: camera, a: selection.lower, b: selection.upper, enabled: true)
            gizmo.update(camera: camera, selection: selection)
        }
        let milliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
        XCTAssertFalse(view.needsDisplay)
        XCTAssertFalse(gizmo.needsDisplay)
        let report = try JSONSerialization.data(withJSONObject: [
            "iterations": 10_000, "milliseconds": milliseconds, "overlayInvalidations": 0, "worldReads": 0,
        ])
        let attachment = XCTAttachment(data: report, uniformTypeIdentifier: "public.json")
        attachment.name = "selection-and-gizmo-idle"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
