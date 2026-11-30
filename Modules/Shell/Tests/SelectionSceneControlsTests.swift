import AppKit
import Editing
import Meshing
import Rendering
import SwiftUI
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class SelectionSceneControlsTests: XCTestCase {
    func testAxisActionsAreContextualAndEdgeTurnsUseTheChosenPivot() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(position: SIMD3(12, 14, -18), forward: simd_normalize(SIMD3<Float>(-9, -12, 20)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: BlockSelection(.zero, .init(x: 5, y: 3, z: 2)))
        XCTAssertTrue(view.quarterTurns.isEmpty)
        let pivot = SIMD3<Double>(0, 0, 0)
        view.selectAxis(.y, pivot: pivot)
        XCTAssertEqual(view.quarterTurns.count, 2)
        var received: (BlockAxis, Int, SIMD3<Double>)?
        view.rotateAtPivot = { received = ($0, $1, $2) }
        let turn = try XCTUnwrap(view.quarterTurns.first)
        view.mouseDown(with: try event(.leftMouseDown, turn.point))
        view.mouseUp(with: try event(.leftMouseUp, turn.point))
        XCTAssertEqual(received?.0, .y)
        XCTAssertEqual(received?.1, 1)
        XCTAssertEqual(received?.2, pivot)
        var mirrors: [BlockAxis] = []
        view.mirrorBlocks = { mirrors.append($0) }
        let rect = try XCTUnwrap(view.mirrorRect)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        view.mouseDown(with: try event(.leftMouseDown, point))
        view.mouseUp(with: try event(.leftMouseUp, point))
        XCTAssertEqual(mirrors, [.y])
        let accessible = try XCTUnwrap(
            view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityLabel() == "Mirror Y" })
        XCTAssertTrue(accessible.accessibilityPerformPress())
        XCTAssertEqual(mirrors, [.y, .y])
    }

    func testEdgeClickSelectsAHingeWhileTheExactWhiteGripKeepsResize() throws {
        let view = SelectionBoundsHandles(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(position: SIMD3(15, 17, -18), forward: simd_normalize(SIMD3<Float>(-11, -14, 20)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, a: .zero, b: .init(x: 7, y: 5, z: 3), enabled: true)
        let handle = try XCTUnwrap(
            view.handles.first { handle in
                guard let (a, b) = handle.edge else { return false }
                return hypot(a.x - b.x, a.y - b.y) > 80
            })
        let (a, b) = try XCTUnwrap(handle.edge)
        let point = CGPoint(x: a.x + (b.x - a.x) * 0.25, y: a.y + (b.y - a.y) * 0.25)
        var anchors: [(BlockAxis, SIMD3<Double>)] = []
        view.edgeSelected = { anchors.append(($0, $1)) }
        view.mouseDown(with: try event(.leftMouseDown, point))
        view.mouseUp(with: try event(.leftMouseUp, point))
        XCTAssertEqual(anchors.count, 1)
        XCTAssertEqual(anchors.first?.1, handle.position)
        let grip = try XCTUnwrap(view.handles.first { $0.edge == nil })
        view.mouseDown(with: try event(.leftMouseDown, grip.point))
        view.mouseUp(with: try event(.leftMouseUp, grip.point))
        XCTAssertEqual(anchors.count, 1)
        XCTAssertNotNil(view.active)
    }

    func testCornerReadoutsAvoidTheirBlockAndOtherControls() throws {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        let marker = CGRect(x: 260, y: 210, width: 30, height: 30)
        let first = try XCTUnwrap(SelectionCornerLabels.labelRect(marker: marker, width: 220, in: area, excluding: []))
        let second = try XCTUnwrap(SelectionCornerLabels.labelRect(marker: marker, width: 220, in: area, excluding: [first]))
        XCTAssertFalse(first.intersects(marker))
        XCTAssertFalse(second.intersects(marker))
        XCTAssertFalse(first.intersects(second))
        XCTAssertTrue(area.contains(first))
        XCTAssertTrue(area.contains(second))
        XCTAssertNil(SelectionCornerLabels.labelRect(marker: marker, width: 900, in: area, excluding: []))
    }

    func testCornerReadoutFieldsFitTheirWholeNumbers() {
        for value in [0, -5, 65, 2943, -578, -30_000_000] {
            let text = NSHostingView(rootView: Text(String(value)).font(Font(SelectionCornerLabels.readoutFont)).fixedSize())
            XCTAssertLessThanOrEqual(text.fittingSize.width, SelectionCornerLabels.fieldWidth(value) - 5, "\(value)")
        }
    }

    func testMixedParityRotationExposesItsActualBlockGridPivot() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(position: SIMD3(12, 14, -18), forward: simd_normalize(SIMD3<Float>(-11, -13, 20)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: BlockSelection(.zero, .init(x: 1, y: 2, z: 3)))
        view.selectAxis(.x)
        let turn = try XCTUnwrap(view.quarterTurns.first)
        view.mouseMoved(with: try event(.mouseMoved, turn.point))
        XCTAssertEqual(view.projection?.center, SIMD3<Double>(1, 1, 2))
        XCTAssertTrue(view.toolTip?.contains("block-grid pivot (1.0, 1.0, 2.0)") == true)
    }

    func testPreviewCanChooseAnotherEdgeWithoutResizingOrAcceptingThePreview() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let camera = CameraSnapshot(position: SIMD3(15, 17, -18), forward: simd_normalize(SIMD3<Float>(-11, -14, 20)), aspect: 4 / 3, inputAt: nil)
        view.update(camera: camera, selection: BlockSelection(.zero, .init(x: 7, y: 5, z: 3)), edgePivotPicking: true)
        let point = try XCTUnwrap(
            [0.25, 1.5, 3, 4.5, 5.75].compactMap { view.projection?.project(SIMD3<Double>(8, $0, 4)) }.first { point in
                !view.interactionControlRects.contains { $0.contains(point) }
            })
        var edits = 0
        view.started = { edits += 1 }
        view.finished = { edits += 1 }
        XCTAssertTrue(view.hitTest(point) === view)
        view.mouseDown(with: try event(.leftMouseDown, point))
        view.mouseUp(with: try event(.leftMouseUp, point))
        XCTAssertEqual(view.selectedAxis, .y)
        XCTAssertEqual(view.selectedPivot, SIMD3<Double>(8, 3, 4))
        XCTAssertEqual(edits, 0)
        XCTAssertEqual(view.quarterTurns.count, 2)
    }

    func testSceneReadoutsAndActionsRenderAtBothPixelScales() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let selection = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 7, y: 3, z: 7))
        editing.select(selection)
        let camera = CameraSnapshot(position: SIMD3(17, 15, -16), forward: simd_normalize(SIMD3<Float>(-13, -13, 20)), aspect: 4 / 3, inputAt: nil)
        let folder = URL(fileURLWithPath: "/private/tmp/structura-ui03-11", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [false, true] {
            let parent = SelectionControlsBackdrop(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            parent.dark = dark
            let gizmo = PlacementGizmo(frame: parent.bounds)
            gizmo.update(camera: camera, selection: selection, canExpand: true)
            gizmo.selectAxis(.y)
            let labels = SelectionCornerLabels(frame: parent.bounds)
            let handles = SelectionBoundsHandles(frame: parent.bounds)
            handles.update(camera: camera, a: editing.cornerA, b: editing.cornerB, enabled: true)
            labels.update(
                camera: camera, editing: editing, enabled: true, controlBounds: parent.bounds, excluding: gizmo.interactionControlRects + handles.controlRects,
                releaseInput: {})
            parent.addSubview(gizmo)
            parent.addSubview(labels)
            parent.addSubview(handles)
            parent.layoutSubtreeIfNeeded()
            XCTAssertEqual(labels.controlRects.count, 2)
            let circles = gizmo.handles.compactMap(\.expansion)
            XCTAssertEqual(circles.count, 3)
            for circle in circles {
                XCTAssertTrue(gizmo.hitTest(circle) === gizmo)
                XCTAssertFalse(labels.controlRects.contains { $0.contains(circle) })
                XCTAssertFalse(gizmo.rotationControlRects.contains { $0.contains(circle) })
            }
            for scale in [1, 2] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: 800 * scale, pixelsHigh: 600 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = parent.bounds.size
                parent.cacheDisplay(in: parent.bounds, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent("selection-\(dark ? "dark" : "light")-\(scale)x.png"))
            }
        }
        await fixture.session.shutdown()
    }

    func testCornerReturnDoesNotApplyAStaleDraftToAnotherSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        editing.select(BlockSelection(point, point))
        editing.selectSurface()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedCells, [point])
        let version = editing.selectionModel.targetVersion
        let labels = SelectionCornerLabels(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let window = SelectionControlsInputWindow(contentRect: labels.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = labels
        defer {
            window.contentView = nil
            window.close()
        }
        let camera = CameraSnapshot(position: SIMD3(12, 14, -18), forward: simd_normalize(SIMD3<Float>(-11, -13, 20)), aspect: 4 / 3, inputAt: nil)
        labels.update(camera: camera, editing: editing, enabled: true, controlBounds: labels.bounds, excluding: [], releaseInput: {})
        await waitForLayout(labels)
        let projected = try XCTUnwrap(camera.project(point.vector + 0.5))
        let marker = CGPoint(x: (CGFloat(projected.x) + 1) * 400, y: (CGFloat(projected.y) + 1) * 300)
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        func startEditing() async throws -> NSTextView {
            labels.mouseDown(with: try event(.leftMouseDown, marker))
            await waitForLayout(labels, when: { !fields(labels).isEmpty })
            let field = try XCTUnwrap(fields(labels).first)
            XCTAssertTrue(window.makeFirstResponder(field))
            return try XCTUnwrap(field.currentEditor() as? NSTextView)
        }
        let unchanged = try await startEditing()
        unchanged.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await waitForLayout(labels, when: { fields(labels).isEmpty })
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        XCTAssertEqual(editing.selectedCells, [point])

        let editor = try await startEditing()
        editor.insertText("9", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let next = BlockPosition(x: 5, y: 2, z: 3)
        editing.select(BlockSelection(next, next))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await waitForLayout(labels, when: { fields(labels).isEmpty })
        XCTAssertEqual(editing.cornerA, next)
        XCTAssertEqual(editing.cornerB, next)
        XCTAssertNil(editing.preview)
        await fixture.session.shutdown()
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
}

@MainActor private final class SelectionControlsBackdrop: NSView {
    var dark = false
    override func draw(_ dirtyRect: NSRect) {
        (dark ? NSColor(calibratedWhite: 0.12, alpha: 1) : .white).setFill()
        dirtyRect.fill()
    }
}

@MainActor private final class SelectionControlsInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
