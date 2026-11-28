import AppKit
import Document
import Editing
import Meshing
import PixelUI
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class CornerPresentationTests: XCTestCase {
    func testCornerBlocksUseTheirOwnColorsAndCoincidentCornersKeepOneReadout() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(32, 8, 8))
        defer { fixture.remove() }
        let editing = EditingSession(document: try await fixture.document(), showPreview: { _ in nil }) { _ in }
        editing.exportMaterials = ScenarioFixture.materials
        let a = BlockPosition(x: 20, y: 2, z: 3)
        let b = BlockPosition(x: 6, y: 2, z: 3)
        let area = CGRect(x: 0, y: 0, width: 640, height: 384)
        let labels = SelectionCornerLabels(frame: area)
        let camera = CameraSnapshot(position: SIMD3(13.5, 3, -12), forward: SIMD3(0, 0, 1), aspect: 640.0 / 384, inputAt: nil, orthographicSpan: 16)
        let firstIsLeft = try XCTUnwrap(camera.project(a.vector + 0.5)).x < 0

        func colors(in controlBounds: CGRect) throws -> (red: Set<Bool>, blue: Set<Bool>) {
            labels.update(camera: camera, editing: editing, enabled: true, controlBounds: controlBounds, excluding: [], releaseInput: {})
            let width = Int(area.width)
            let height = Int(area.height)
            let context = try XCTUnwrap(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(area)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            labels.draw(area)
            NSGraphicsContext.restoreGraphicsState()
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            var red: Set<Bool> = []
            var blue: Set<Bool> = []
            for offset in stride(from: 0, to: width * height * 4, by: 4) where bytes[offset + 3] > 170 {
                let left = offset / 4 % width < width / 2
                if Int(bytes[offset]) > Int(bytes[offset + 2]) + 80 { red.insert(left) }
                if Int(bytes[offset + 2]) > Int(bytes[offset]) + 80 { blue.insert(left) }
            }
            return (red, blue)
        }

        editing.resizeSelection(a: a, b: b)
        await editing.waitForSelection()
        XCTAssertEqual(editing.cornerA, a)
        XCTAssertEqual(editing.cornerB, b)
        let normal = try colors(in: area)
        XCTAssertEqual(normal.red, [firstIsLeft])
        XCTAssertEqual(normal.blue, [!firstIsLeft])
        XCTAssertEqual(labels.controlRects.count, 2)
        let tight = try colors(in: CGRect(x: 0, y: 0, width: 20, height: 20))
        XCTAssertTrue(labels.controlRects.isEmpty)
        XCTAssertEqual(tight.red, normal.red)
        XCTAssertEqual(tight.blue, normal.blue)

        editing.resizeSelection(a: a, b: a)
        await editing.waitForSelection()
        let single = try colors(in: area)
        XCTAssertTrue(single.red.isEmpty)
        XCTAssertTrue(single.blue.isEmpty)
        XCTAssertEqual(labels.controlRects.count, 1)
        await editing.finish()
    }

    func testCornersAndGizmoKeepThePublishedPlacementDuringFirstRepeatedAndCancelledUploads() async throws {
        let fixture = try ScenarioFixture(size: SIMD3(32, 8, 8))
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        let document = try await fixture.document()
        let probe = CornerPresentationUpload()
        let editing = EditingSession(document: document, showPreview: { try await probe.show($0) }) { _ in }
        editing.exportMaterials = ScenarioFixture.materials
        editing.choosePointerTool(.select)
        editing.setApplyImmediately(false)
        let original = BlockSelection(.init(x: 2, y: 1, z: 1), .init(x: 4, y: 2, z: 3))
        editing.select(original)
        await editing.waitForSelection()
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 2), palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: [0, 1, 1, 1], objects: [])
        let area = CGRect(x: 0, y: 0, width: 1000, height: 750)
        let labels = SelectionCornerLabels(frame: area)
        let gizmo = PlacementGizmo(frame: area)
        let camera = CameraSnapshot(
            position: SIMD3(10, 12, 22), forward: simd_normalize(SIMD3<Float>(-1, -10, -20)), aspect: 4 / 3, inputAt: nil, orthographicSpan: 40)
        func update(_ selection: BlockSelection) async -> [CGRect] {
            let displayed = editing.presentedPreview?.proposal.placement?.selection ?? editing.selection
            gizmo.update(camera: camera, selection: displayed)
            labels.update(
                camera: camera, editing: editing, enabled: true, controlBounds: area, excluding: gizmo.interactionControlRects, releaseInput: {})
            let expected = self.axisLabels(for: selection)
            await waitForLayout(labels, when: { self.axisLabels(in: labels) == expected })
            XCTAssertEqual(self.axisLabels(in: labels), expected)
            XCTAssertEqual(labels.controlRects.count, 2)
            XCTAssertEqual(gizmo.projection?.center, selection.lower.vector + GridOrientation.identity.pivot(size: selection.dimensions))
            XCTAssertNil(labels.window)
            return labels.controlRects
        }
        var shown = original
        var rectangles = await update(shown)
        for x in [8, 11, 14] {
            let began = expectation(description: "Corner upload at \(x) held")
            let gate = PlacementBodyReadGate(began)
            defer { Task { await gate.release() } }
            probe.next = gate
            let body = editing.presentedPreview?.render?.identity
            let plan = PlacementPlan(clipboard: value, origin: .init(x: x, y: 1, z: 1), repeatCount: 2, step: SIMD3(3, 0, 0))
            editing.replacePreview(.placement(plan), accepting: nil)
            await fulfillment(of: [began], timeout: 5)
            let pending = editing.previewWork.task
            XCTAssertEqual(editing.preview?.placement?.origin, plan.origin)
            XCTAssertNotEqual(plan.selection, shown)
            let heldRectangles = await update(shown)
            XCTAssertEqual(heldRectangles, rectangles)
            XCTAssertEqual(editing.presentedPreview?.render?.identity, body)
            XCTAssertEqual(editing.selection, original)
            if x == 14 {
                editing.cancel()
                _ = await update(original)
            }
            await gate.release()
            await pending?.value
            await editing.previewWork.wait()
            if x == 14 {
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                _ = await update(original)
            } else {
                shown = plan.selection
                rectangles = await update(shown)
                XCTAssertNotEqual(editing.presentedPreview?.render?.identity, body)
            }
        }
        let status = await document.status()
        let history = await document.history()
        XCTAssertEqual(status.revision, 0)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await editing.finish()
    }

    private func axisLabels(for selection: BlockSelection) -> [String] {
        [selection.lower, selection.upper].flatMap { point in BlockAxis.allCases.map { "\($0.rawValue) · \(point[$0])" } }.sorted()
    }

    private func axisLabels(in view: NSView) -> [String] {
        hints(in: view).compactMap { hint in
            guard let line = hint.accessibilityHelp()?.components(separatedBy: "\n").first,
                BlockAxis.allCases.contains(where: { line.hasPrefix($0.rawValue + " · ") })
            else { return nil }
            return line
        }.sorted()
    }

    private func hints(in view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap { hints(in: $0) }
    }
}

@MainActor private final class CornerPresentationUpload {
    var next: PlacementBodyReadGate?
    func show(_ geometry: PreviewGeometry?) async throws -> PreparedPreview? {
        guard let geometry else { return nil }
        let gate = next
        next = nil
        await gate?.wait()
        try Task.checkCancellation()
        return PreparedPreview(origin: geometry.origin)
    }
}
