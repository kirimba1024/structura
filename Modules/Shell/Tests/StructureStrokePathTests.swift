import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class StructureStrokePathTests: XCTestCase {
    private var expected: Set<BlockPosition> {
        Set(
            (8...16).flatMap { x in [BlockPosition(x: x, y: 1, z: 8), .init(x: x, y: 1, z: 16)] }
                + (8...16).flatMap { z in [BlockPosition(x: 8, y: 1, z: z), .init(x: 16, y: 1, z: z)] })
    }

    func testHeldReadPreservesEveryCornerAndReleaseWithOneUndo() async throws {
        let began = expectation(description: "First structure ray held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try structurePathFixture(gate: gate)
        let editing = fixture.editing
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        await fulfillment(of: [began], timeout: 3)
        editing.sampleStructureStroke(fixture.ray(16, 8))
        editing.sampleStructureStroke(fixture.ray(16, 16))
        editing.sampleStructureStroke(fixture.ray(8, 16))
        editing.releaseStructureStroke(fixture.ray(8, 8))
        editing.sampleStructureStroke(fixture.ray(32, 32))
        await gate.release()
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        guard case .stamps(let plan) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(Set(plan.edits.map { $0.selection.lower }), expected)
        XCTAssertEqual(editing.placement.pendingStructureSamples, 0)
        XCTAssertEqual(editing.placement.structureSampleStorageBytes, 0)
        XCTAssertEqual(fixture.previews.count, 1)
        let untouched = await editing.document.history()
        XCTAssertTrue(untouched.entries.isEmpty)
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        let placed = try await editing.document.readSelection(fixture.area)
        for cell in expected { XCTAssertEqual(placed.state(cell)?.name, "minecraft:dirt") }
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(fixture.area)
        for cell in expected { XCTAssertEqual(undone.state(cell)?.name, "minecraft:air") }
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.readSelection(fixture.area)
        XCTAssertEqual(redone.indices, placed.indices)
        await editing.finish()
    }

    func testActivePathPublishesEachBoundWithoutDetailedPreparation() async throws {
        let fixture = try structurePathFixture()
        let editing = fixture.editing
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        await editing.placement.waitForStamping()
        XCTAssertEqual(editing.structureStrokeBounds.count, 1)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertNil(editing.presentedPreview?.edit)
        XCTAssertEqual(fixture.previews.count, 0)
        editing.sampleStructureStroke(fixture.ray(16, 8))
        await editing.placement.waitForStamping()
        XCTAssertEqual(editing.structureStrokeBounds.count, 9)
        XCTAssertEqual(fixture.previews.count, 0)
        editing.cancelStroke()
        XCTAssertTrue(editing.structureStrokeBounds.isEmpty)
        XCTAssertEqual(editing.placement.structureSampleStorageBytes, 0)
        await editing.finish()
    }

    func testCancelledUploadCannotHoldTheNextStrokeOrReplaceItsBounds() async throws {
        let began = expectation(description: "Previous exact upload held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try structurePathFixture(previewGate: gate)
        let editing = fixture.editing
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        editing.releaseStructureStroke(fixture.ray(9, 8))
        await editing.placement.waitForStamping()
        await fulfillment(of: [began], timeout: 3)
        editing.cancel()
        editing.paste(stamping: true)
        editing.placement.spacing = 1
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(16, 8)))
        editing.sampleStructureStroke(fixture.ray(16, 16))
        await editing.placement.waitForStamping()
        let latest = editing.structureStrokeBounds
        XCTAssertEqual(latest.count, 9)
        await gate.release()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.structureStrokeBounds, latest)
        XCTAssertNil(editing.presentedPreview?.render)
        editing.cancelStroke()
        await editing.finish()
    }

    func testOverflowCancelsTheEntireGestureAndReleasesItsStorage() async throws {
        let began = expectation(description: "Overflow surface held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try structurePathFixture(gate: gate)
        let editing = fixture.editing
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        await fulfillment(of: [began], timeout: 3)
        for _ in 0...BrushStrokeSamples.capacity { editing.sampleStructureStroke(fixture.ray(16, 8)) }
        XCTAssertFalse(editing.placement.drawingStructureStroke)
        XCTAssertEqual(editing.placement.pendingStructureSamples, 0)
        XCTAssertEqual(editing.placement.structureSampleStorageBytes, 0)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("queue is full"), editing.statusModel.message)
        await gate.release()
        await editing.placement.waitForStamping()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }

    func testLargeOverlappingCopiesKeepTheirBoundsAndTypedDataWithOneUndo() async throws {
        let fixture = try structurePathFixture()
        let editing = fixture.editing
        let typed: NBT = .compound(["id": .string("minecraft:barrel"), "x": .int(0), "y": .int(0), "z": .int(0), "Foreign": .long(9_007_199_254_740_993)])
        var indices = [UInt32](repeating: 0, count: 43 * 22 * 28)
        indices[0] = 1
        let clipboard = AsyncTestCheckpoint(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(43, 22, 28),
                palette: [.init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:barrel", properties: [:])], indices: indices,
                objects: [.init(position: .zero, data: typed)]))
        editing.placement.stamp = StampPlacement(clipboard: clipboard.value, anchor: .zero, predicate: .any, includeAir: true)
        editing.placement.spacing = 4
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        editing.sampleStructureStroke(fixture.ray(16, 8))
        editing.sampleStructureStroke(fixture.ray(16, 16))
        editing.sampleStructureStroke(fixture.ray(8, 16))
        await editing.placement.waitForStamping()
        XCTAssertEqual(editing.structureStrokeBounds.count, 7)
        XCTAssertEqual(fixture.previews.count, 0)
        editing.releaseStructureStroke(fixture.ray(8, 8))
        await editing.placement.waitForStamping()
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertTrue(column?.blockEntities.contains { $0.position == .init(x: 8, y: 1, z: 12) && $0.data["Foreign"] == .long(9_007_199_254_740_993) } == true)
        XCTAssertEqual(editing.placement.stamp?.clipboard.objects, clipboard.value.objects)
        editing.undo()
        await editing.waitForAction()
        let undone = AsyncTestCheckpoint(try await editing.document.readSelection(fixture.area))
        XCTAssertEqual(undone.value.state(.init(x: 8, y: 1, z: 12))?.name, "minecraft:air")
        await editing.finish()
    }
}
