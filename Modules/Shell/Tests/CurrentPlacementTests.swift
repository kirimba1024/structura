import AppKit
import Document
import Editing
import MapsCore
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class CurrentPlacementTests: XCTestCase {
    func testMirrorDefaultsToHorizontalAndKeepsTheRotationAxisIndependent() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bed = BlockState(name: "minecraft:yellow_bed", properties: ["facing": "west", "part": "foot", "occupied": "false"])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [bed, stone], indices: [0, 1], objects: [])
        let target = BlockPosition(x: 12, y: 1, z: 3)
        let bytes = try Data(contentsOf: fixture.file)
        editing.retainClipboard(value)
        editing.paste(followCursor: false)
        editing.movePreview(to: target)
        XCTAssertEqual(editing.transformAxis, .y)
        XCTAssertEqual(editing.mirrorAxis, .x)
        editing.transform(mirror: true)
        await editing.waitForAction()
        let mirrored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(mirrored.origin, target)
        XCTAssertEqual(mirrored.clipboard.state(.zero), stone)
        XCTAssertEqual(mirrored.clipboard.state(.init(x: 1, y: 0, z: 0))?.properties["facing"], "east")
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(editing.transformAxis, .y)
        editing.transform(mirror: true)
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.clipboard.state(.zero), bed)
        XCTAssertEqual(editing.preview?.placement?.clipboard.state(.init(x: 1, y: 0, z: 0)), stone)
        editing.mirrorAxis = .y
        await editing.rotationWork.wait()
        XCTAssertTrue(editing.rotationAxes.contains(.y))
        editing.transform(mirror: false)
        await editing.waitForAction()
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size, SIMD3(1, 1, 2))
        XCTAssertEqual(editing.preview?.placement?.origin, target)
        XCTAssertEqual(editing.mirrorAxis, .y)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testRejectedMirrorShowsTheReasonKeepsThePreviewAndAllowsCancelOrCorrection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let sign = BlockState(name: "minecraft:oak_sign", properties: ["rotation": "0", "waterlogged": "false"])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [sign], indices: [0], objects: [])
        let target = BlockPosition(x: 12, y: 1, z: 3)
        let bytes = try Data(contentsOf: fixture.file)
        editing.retainClipboard(value)
        editing.paste(followCursor: false)
        editing.movePreview(to: target)
        editing.mirrorAxis = .y
        for cancel in [true, false] {
            editing.transform(mirror: true)
            await editing.waitForAction()
            await editing.previewWork.wait()
            let reason = try XCTUnwrap(editing.statusModel.actionError)
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertTrue(reason.hasPrefix("Mirror:"), reason)
            XCTAssertTrue(session.issues.issues.contains { $0.text.contains(reason) })
            XCTAssertEqual(plan.clipboard.state(.zero), sign)
            XCTAssertEqual(plan.origin, target)
            XCTAssertFalse(EditorCommand.apply.enabled(in: session))
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            if cancel {
                editing.cancel()
                XCTAssertNil(editing.statusModel.actionError)
                XCTAssertNil(editing.preview)
                editing.paste(followCursor: false)
                editing.movePreview(to: target)
            }
        }
        editing.mirrorAxis = .x
        editing.transform(mirror: true)
        XCTAssertNil(editing.statusModel.actionError)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.statusModel.actionError)
        editing.apply()
        await editing.waitForAction()
        let placed = try await editing.document.readSelection(BlockSelection(target, target))
        XCTAssertEqual(placed.state(.zero)?.name, sign.name)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(BlockSelection(target, target))
        XCTAssertEqual(restored.state(.zero), fixture.value.state(target))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testCursorFollowingTransformsKeepTheWorldAnchorAndReturnAfterAFullCycle() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = BlockSelection(.zero, .init(x: 7, y: 6, z: 10))
        let value = try await editing.document.readSelection(source)
        editing.retainClipboard(value)
        editing.clipboardAnchor = .init(x: 2, y: 1, z: 3)
        editing.paste(followCursor: true)
        editing.movePreview(to: .init(x: -18, y: 2, z: -20))
        let initial = try XCTUnwrap(editing.preview?.placement)
        let anchor = editing.clipboardAnchor
        let fixed = initial.origin + anchor
        editing.transformAxis = .y
        for _ in 0..<4 {
            editing.transform(mirror: false)
            await editing.waitForAction()
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertEqual(plan.origin + editing.clipboardAnchor, fixed)
            XCTAssertTrue(editing.placement.followsCursor)
            XCTAssertEqual(plan.source, initial.source)
        }
        for _ in 0..<2 {
            editing.transform(mirror: true)
            await editing.waitForAction()
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertEqual(plan.origin + editing.clipboardAnchor, fixed)
            XCTAssertTrue(editing.placement.followsCursor)
        }
        let restored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(restored.origin, initial.origin)
        XCTAssertEqual(restored.clipboard.indices, value.indices)
        XCTAssertEqual(restored.clipboard.objects, value.objects)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        await editing.previewWork.wait()
        editing.placement.freezePlacement()
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.history()
        XCTAssertEqual(undone.cursor, 0)
        await fixture.session.shutdown()
    }

    func testRotatingPastedClipboardKeepsItsContentsAndNeverRemovesTheOldSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let target = BlockPosition(x: 9, y: 1, z: 5)
        editing.choose(source, extending: false)
        let clipboard = try await editing.document.readSelection(BlockSelection(source, source))
        editing.retainClipboard(clipboard)
        editing.paste()
        XCTAssertTrue(editing.placement.followsCursor)
        editing.movePreview(to: target)
        editing.blockTransform.rotate(1, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertNil(plan.source)
        XCTAssertEqual(plan.origin, target)
        XCTAssertEqual(plan.clipboard.objects.first?.data["CustomChest"], .long(99))
        editing.brushModel.applyImmediately = false
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        let before = await editing.document.history()
        XCTAssertEqual(before.entries.count, 0)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(source.column)
        XCTAssertEqual(column?.blockEntities.count, 2)
        XCTAssertEqual(editing.selection, BlockSelection(target, target))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(source.column)
        XCTAssertEqual(restored?.blockEntities.count, 1)
        XCTAssertEqual(editing.selection, BlockSelection(source, source))
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, BlockSelection(target, target))
        await session.shutdown()
    }

    func testPasteClickWaitsForItsCursorTargetAndHasOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: []))
        editing.paste()
        XCTAssertNotNil(editing.preview)
        editing.brushModel.applyImmediately = true
        let ray = BlockRay(origin: SIMD3(10.375, 12, 6.625), direction: SIMD3(0, -1, 0))
        editing.confirmPlacement(ray)
        await editing.placement.waitForTracking()
        for _ in 0..<10 { await Task.yield() }
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(10, 1, 6), stone)
        XCTAssertEqual(editing.selection?.lower, BlockPosition(x: 10, y: 1, z: 6))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await session.shutdown()
    }

    func testFixedPasteCoordinatesRejectPaintingAndConfirmTheDisplayedTargetWithOneUndo() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let bytes = try Data(contentsOf: fixture.file)
            let target = BlockPosition(x: 9, y: 2, z: 2)
            let glass = BlockState(name: "minecraft:glass", properties: [:])
            editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: []))
            editing.setApplyImmediately(immediate)
            session.pasteClipboard()
            editing.setPlacementCoordinate(.x, to: Double(target.x))
            editing.setPlacementCoordinate(.y, to: Double(target.y))
            editing.setPlacementCoordinate(.z, to: Double(target.z))
            XCTAssertNotNil(editing.paintClipboard)
            XCTAssertFalse(editing.placement.followsCursor)
            XCTAssertEqual(editing.preview?.placement?.origin, target)
            let ray = fixture.ray(14.5)
            XCTAssertFalse(editing.beginStructureStroke(ray))
            editing.confirmPlacement(ray)
            await editing.placement.waitForTracking()
            await editing.waitForAction()
            if !immediate {
                XCTAssertEqual(editing.preview?.placement?.origin, target)
                let unchanged = await editing.document.history()
                XCTAssertTrue(unchanged.entries.isEmpty)
                editing.apply()
                await editing.waitForAction()
            }
            let column = try await editing.document.column(.init(x: 0, z: 0))
            let history = await editing.document.history()
            XCTAssertEqual(column?.sections[0]?.state(9, 2, 2), glass)
            XCTAssertEqual(column?.sections[0]?.state(14, 1, 2), .air)
            XCTAssertEqual(history.entries.count, 1)
            let applied = try XCTUnwrap(editing.statusModel.history.entries.last { editing.editHistory.worldCommand($0) != nil })
            editing.cancel()
            editing.restoreHistory(to: applied.index - 1)
            await editing.waitForAction()
            let undone = try await editing.document.column(.init(x: 0, z: 0))
            XCTAssertEqual(undone?.sections[0]?.state(9, 2, 2), .air)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
        }
    }

    func testManyBlockMotionsOnlyPreviewUntilReleaseAndCommitTheLastTargetOnce() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let target = BlockPosition(x: 12, y: 3, z: 6)
        editing.choose(source, extending: false)
        editing.brushModel.applyImmediately = true
        session.interactionHistory?.beginGesture()
        for i in 0..<100 { editing.blockTransform.move(BlockPosition(x: 6 + i % 6, y: 2, z: 6), in: editing) }
        editing.blockTransform.move(target, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let before = await editing.document.history()
        XCTAssertEqual(before.entries.count, 0)
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let after = await editing.document.history()
        session.interactionHistory?.endGesture()
        session.interactionHistory?.flush()
        XCTAssertEqual(after.entries.count, 1)
        XCTAssertEqual(editing.selection?.lower, target)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower, source)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower, target)
        await session.shutdown()
    }

    func testConsecutiveMovesAndHistoryBranchRestoreTheSelectionAndGizmoWithTheWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let first = BlockPosition(x: 9, y: 2, z: 5)
        let second = BlockPosition(x: 12, y: 3, z: 6)
        let branch = BlockPosition(x: 7, y: 1, z: 3)
        editing.choose(source, extending: false)
        editing.selectedCells = [source]
        editing.selectionModel.thickness = 2
        let original = editing.selectionModel.snapshot
        editing.setApplyImmediately(true)
        fixture.session.interactionHistory?.flush()
        let baseline = editing.statusModel.history.cursor
        func move(to point: BlockPosition) async {
            fixture.session.interactionHistory?.beginGesture()
            editing.blockTransform.move(point, in: editing)
            await editing.blockTransform.waitUntilIdle()
            editing.blockTransform.finish(in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.waitForAction()
            fixture.session.interactionHistory?.endGesture()
            fixture.session.interactionHistory?.flush()
        }
        func verify(at point: BlockPosition) async throws {
            XCTAssertEqual(editing.selection, BlockSelection(point, point))
            let column = try await editing.document.column(point.column)
            XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name, "minecraft:chest")
            let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            let parent = NSView(frame: view.frame)
            parent.addSubview(view)
            let center = point.vector + SIMD3(repeating: 0.5)
            let camera = CameraSnapshot(position: center + SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 4 / 3, inputAt: nil)
            view.update(camera: camera, selection: editing.selection)
            XCTAssertEqual(view.projection?.center, center)
            XCTAssertNotEqual(view.handles.first?.start, view.projection?.project(point.vector))
            XCTAssertEqual(view.handles.count, 3)
            withExtendedLifetime(parent) {
                for handle in view.handles {
                    XCTAssertGreaterThan(hypot(handle.end.x - handle.start.x, handle.end.y - handle.start.y), 20)
                    let midpoint = CGPoint(x: (handle.start.x + handle.end.x) / 2, y: (handle.start.y + handle.end.y) / 2)
                    XCTAssertTrue(view.hitTest(midpoint) === view)
                }
            }
        }
        await move(to: first)
        await move(to: second)
        let accepted = editing.statusModel.history.cursor
        try await verify(at: second)
        editing.undo()
        await editing.waitForAction()
        try await verify(at: first)
        editing.undo()
        await editing.waitForAction()
        try await verify(at: source)
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        editing.restoreHistory(to: accepted)
        await editing.waitForAction()
        try await verify(at: second)
        editing.restoreHistory(to: baseline)
        await editing.waitForAction()
        try await verify(at: source)
        await move(to: branch)
        try await verify(at: branch)
        XCTAssertFalse(editing.editHistory.canRedo)
        editing.undo()
        await editing.waitForAction()
        try await verify(at: source)
        editing.redo()
        await editing.waitForAction()
        try await verify(at: branch)
        await fixture.session.shutdown()
    }
}
