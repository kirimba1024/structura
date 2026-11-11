import AppKit
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SelectionHandlePriorityTests: XCTestCase {
    func testExactFlatTopHandleWinsTheOverlappingYAxis() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        session.input.active = true
        session.input.prefersLook = false
        editing.select(BlockSelection(.zero, .init(x: 7, y: 0, z: 7)))
        await editing.waitForSelection()
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1280, height: 900)
        viewport.layoutSubtreeIfNeeded()
        let camera = CameraSnapshot(
            position: SIMD3(4, 16, -20), forward: simd_normalize(SIMD3<Float>(0, -15.5, 24)), aspect: 1280 / 900, inputAt: nil, orthographicSpan: 24)
        viewport.updateGizmo(camera: camera)
        let face = try XCTUnwrap(viewport.selectionHandles.handles.first { $0.grip == .init(0, 1, 0) })
        XCTAssertTrue(viewport.gizmo.hitTest(face.point) === viewport.gizmo, "The fixture must reproduce the Y-axis overlap")
        XCTAssertEqual(viewport.selectionHandles.handle(at: face.point)?.grip, face.grip)
        XCTAssertTrue(viewport.hitTest(face.point) === viewport.selectionHandles)
        viewport.selectionHandles.mouseMoved(with: try event(.mouseMoved, face.point))
        XCTAssertTrue(viewport.selectionHandles.toolTip?.hasPrefix("Resize selection only") == true)
        try snapshot(viewport, name: "bounds-priority-hover")
        _ = viewport.cancelTransientInteraction()
        await session.shutdown()
    }

    func testResizeThroughTheViewportKeepsDataAndHistoryAndEscRejectsALateRelease() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        session.input.active = true
        session.input.prefersLook = false
        editing.select(BlockSelection(.zero, .init(x: 7, y: 0, z: 7)))
        await editing.waitForSelection()
        let bytes = try Data(contentsOf: fixture.file)
        let digest = await editing.document.snapshot().stateDigest
        let history = await editing.document.history()
        let revision = await editing.document.revision
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1280, height: 900)
        viewport.layout()
        let camera = CameraSnapshot(
            position: SIMD3(4, 16, -20), forward: simd_normalize(SIMD3<Float>(0, -15.5, 24)), aspect: 1280 / 900, inputAt: nil, orthographicSpan: 24)
        viewport.updateGizmo(camera: camera)
        let face = try XCTUnwrap(viewport.selectionHandles.handles.first { $0.grip == .init(0, 1, 0) })
        let vector = try XCTUnwrap(face.vectors[1])
        let receiver = try XCTUnwrap(viewport.hitTest(face.point))
        XCTAssertTrue(receiver === viewport.selectionHandles)
        let end = CGPoint(x: face.point.x + vector.x * 3, y: face.point.y + vector.y * 3)
        receiver.mouseDown(with: try event(.leftMouseDown, face.point))
        receiver.mouseDragged(with: try event(.leftMouseDragged, end))
        XCTAssertTrue(viewport.selectionHandles.isDragging)
        XCTAssertFalse(viewport.gizmo.isDragging)
        XCTAssertEqual(editing.selection, BlockSelection(.zero, .init(x: 7, y: 0, z: 7)))
        try snapshot(viewport, name: "bounds-priority-drag")
        receiver.mouseUp(with: try event(.leftMouseUp, end))
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        XCTAssertNil(editing.preview)
        viewport.updateGizmo(camera: camera)
        for handle in viewport.gizmo.handles { XCTAssertTrue(viewport.hitTest(handle.end) === viewport.gizmo) }
        for point in viewport.gizmo.handles.compactMap(\.expansion) { XCTAssertTrue(viewport.hitTest(point) === viewport.gizmo) }
        let next = try XCTUnwrap(viewport.selectionHandles.handles.first { $0.grip == .init(0, 1, 0) })
        session.input.shiftHeld = true
        XCTAssertNil(viewport.selectionHandles.handle(at: next.point))
        session.input.shiftHeld = false
        viewport.selectionHandles.mouseDown(with: try event(.leftMouseDown, next.point))
        viewport.selectionHandles.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: next.point.x, y: next.point.y + 60)))
        XCTAssertTrue(viewport.selectionHandles.isDragging)
        XCTAssertTrue(viewport.cancelTransientInteraction())
        viewport.selectionHandles.mouseUp(with: try event(.leftMouseUp, CGPoint(x: next.point.x, y: next.point.y + 60)))
        XCTAssertEqual(editing.selection, BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        let afterHistory = await editing.document.history()
        let afterRevision = await editing.document.revision
        XCTAssertEqual(afterHistory.cursor, history.cursor)
        XCTAssertEqual(afterRevision, revision)
        let after = await editing.document.snapshot().stateDigest
        XCTAssertEqual(after, digest)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        editing.select(BlockSelection(.zero, .zero))
        await editing.waitForSelection()
        viewport.updateGizmo(camera: camera)
        XCTAssertTrue(viewport.selectionHandles.handles.isEmpty)
        XCTAssertFalse(viewport.gizmo.handles.isEmpty)
        await session.shutdown()
    }

    func testCameraAndSelectionMatrixPreservesExactHandlesAxesAndReachableEdges() throws {
        let size = CGSize(width: 1280, height: 900)
        let area = CGRect(origin: .zero, size: size)
        let axes = PlacementGizmo(frame: area)
        let bounds = SelectionBoundsHandles(frame: area)
        let selections = [
            BlockSelection(.zero, .init(x: 7, y: 0, z: 7)), BlockSelection(.zero, .init(x: 1, y: 0, z: 0)),
            BlockSelection(.zero, .init(x: 3, y: 2, z: 4)), BlockSelection(.init(x: -32, y: -12, z: -31), .init(x: 31, y: 7, z: 32)),
            BlockSelection(.init(x: -16, y: -5, z: -8), .init(x: -9, y: -5, z: -1)),
        ]
        var exact = 0
        var edges = 0
        var layouts = 0
        for selection in selections {
            for perspective in [false, true] {
                for distance in [1.4, 3.0] {
                    for x in [-1.0, 1.0] {
                        for y in [-1.0, 1.0] {
                            for z in [-1.0, 1.0] {
                                let center = (selection.lower.vector + selection.upper.vector + 1) / 2
                                let span = Double(max(selection.dimensions.x, selection.dimensions.y, selection.dimensions.z))
                                let direction = simd_normalize(SIMD3(x, y, z))
                                let camera = CameraSnapshot(
                                    position: center + direction * max(12, span * distance), forward: SIMD3<Float>(-direction),
                                    aspect: Float(size.width / size.height), inputAt: nil,
                                    orthographicSpan: perspective ? nil : Float(max(8, span * distance)))
                                axes.update(camera: camera, selection: selection, canExpand: true)
                                bounds.update(
                                    camera: camera, a: selection.lower, b: selection.upper, enabled: true,
                                    excluding: axes.rotationControlBounds.map { [$0] } ?? [])
                                XCTAssertEqual(axes.projection?.center, selection.lower.vector + GridOrientation.identity.pivot(size: selection.dimensions))
                                let positions = bounds.handles.map(\.position)
                                bounds.blocksEdgeHit = nil
                                let targets = bounds.handles.filter { $0.edge == nil && bounds.handle(at: $0.point)?.grip == $0.grip }
                                bounds.blocksEdgeHit = { [weak axes] point in axes?.hitTest(point) != nil }
                                for handle in targets {
                                    XCTAssertEqual(bounds.handle(at: handle.point)?.grip, handle.grip)
                                    exact += 1
                                    bounds.mouseMoved(with: try event(.mouseMoved, handle.point))
                                    XCTAssertNotNil(bounds.toolTip)
                                }
                                for handle in bounds.handles {
                                    guard let edge = handle.edge else { continue }
                                    for t in [0.2, 0.4, 0.6, 0.8] {
                                        let point = CGPoint(x: edge.0.x * (1 - t) + edge.1.x * t, y: edge.0.y * (1 - t) + edge.1.y * t)
                                        guard axes.hitTest(point) == nil else { continue }
                                        if bounds.handle(at: point)?.grip == handle.grip {
                                            edges += 1
                                            break
                                        }
                                    }
                                }
                                XCTAssertEqual(bounds.handles.map(\.position), positions)
                                layouts += 1
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(layouts, 160)
        XCTAssertGreaterThan(exact, 300)
        XCTAssertGreaterThan(edges, 100)
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try JSONSerialization.data(
                withJSONObject: ["layouts": layouts, "exactHandles": exact, "reachableEdges": edges, "axesRelocated": 0], options: [.prettyPrinted]
            )
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("bounds-priority-matrix.json"))
        }
    }

    private func snapshot(_ view: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
}
