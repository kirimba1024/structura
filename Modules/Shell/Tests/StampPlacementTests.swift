import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell
@testable import WorldModel

final class StampPlacementTests: XCTestCase {
    @MainActor func testRayStampUsesTheHitFaceAndDragSpacingWithoutApply() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        await fixture.editing.placement.waitForStamping()
        let first = await fixture.document.status()
        XCTAssertTrue(first.canUndo)
        XCTAssertNil(fixture.editing.preview)
        let initial = await fixture.state(2)
        XCTAssertEqual(initial, "minecraft:glass")
        fixture.editing.stamp(fixture.ray(2), spaced: true)
        await fixture.editing.placement.waitForStamping()
        let repeated = await fixture.document.status()
        XCTAssertEqual(repeated.revision, first.revision, "The same drag sample must not stack copies on its own new blocks")
        fixture.editing.stamp(fixture.ray(3), spaced: true)
        await fixture.editing.placement.waitForStamping()
        let skipped = await fixture.state(3)
        XCTAssertEqual(skipped, "minecraft:air")
        fixture.editing.stamp(fixture.ray(6), spaced: true)
        await fixture.editing.placement.waitForStamping()
        let spaced = await fixture.state(6)
        XCTAssertEqual(spaced, "minecraft:glass")
        fixture.editing.placement.freezeStamping()
        XCTAssertTrue(fixture.editing.isStamping)
        fixture.editing.stamp(fixture.ray(7), spaced: true)
        await fixture.editing.placement.waitForStamping()
        let resumed = await fixture.state(7)
        XCTAssertEqual(resumed, "minecraft:glass")
        await fixture.editing.finish()
    }

    @MainActor func testPendingClicksArePreservedWhileDragSamplesAreCoalesced() async throws {
        let began = expectation(description: "First stamp target read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        await fulfillment(of: [began], timeout: 2)
        fixture.editing.stamp(fixture.ray(6))
        fixture.editing.stamp(fixture.ray(10))
        fixture.editing.stamp(fixture.ray(11), spaced: true)
        fixture.editing.stamp(fixture.ray(14), spaced: true)
        await gate.release()
        await fixture.editing.placement.waitForStamping()
        for x in [2, 6, 10, 14] {
            let state = await fixture.state(x)
            XCTAssertEqual(state, "minecraft:glass")
        }
        let skipped = await fixture.state(11)
        XCTAssertEqual(skipped, "minecraft:air")
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 4)
        await fixture.editing.finish()
    }

    @MainActor func testCancelledStampReadCannotApplyAfterStopping() async throws {
        let began = expectation(description: "Stamp target read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        let pending = Task { await fixture.editing.placement.waitForStamping() }
        await fulfillment(of: [began], timeout: 2)
        fixture.editing.placement.stopStamping()
        await gate.release()
        await pending.value
        let status = await fixture.document.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(fixture.editing.isStamping)
        XCTAssertNil(fixture.editing.preview)
        let original = await fixture.state(2)
        XCTAssertEqual(original, "minecraft:air")
        await fixture.editing.finish()
    }

    @MainActor func testStampQueueAcceptsSixteenPendingClicksAndReportsOverflow() async throws {
        let began = expectation(description: "First stamp read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.prepare()
        let ray = BlockRay(origin: SIMD3(2.5, 64, 2.5), direction: SIMD3(0, -1, 0))
        fixture.editing.stamp(ray)
        await fulfillment(of: [began], timeout: 2)
        for _ in 0..<16 { fixture.editing.stamp(ray) }
        fixture.editing.stamp(ray)
        XCTAssertEqual(fixture.editing.statusModel.message, "Wait for the pending stamps to finish")
        await gate.release()
        await fixture.editing.placement.waitForStamping()
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 17)
        XCTAssertFalse(fixture.editing.placement.reading)
        await fixture.editing.finish()
    }

    @MainActor func testFreezeDropsPendingStampAndKeepsAcceptedCopyForUndo() async throws {
        let began = expectation(description: "Next column read began")
        let gate = StampReadGate(began: began, released: true)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.prepare()
        fixture.editing.stamp(fixture.ray(2))
        await fixture.editing.placement.waitForStamping()
        await gate.arm()
        fixture.editing.stamp(fixture.ray(18))
        let pending = Task { await fixture.editing.placement.waitForStamping() }
        await fulfillment(of: [began], timeout: 2)
        fixture.editing.stamp(fixture.ray(6))
        fixture.editing.placement.freezeStamping()
        await gate.release()
        await pending.value
        let accepted = await fixture.state(2)
        let dropped = await fixture.state(6)
        XCTAssertEqual(accepted, "minecraft:glass")
        XCTAssertEqual(dropped, "minecraft:air")
        XCTAssertTrue(fixture.editing.isStamping)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let restored = await fixture.state(2)
        XCTAssertEqual(restored, "minecraft:air")
        await fixture.editing.finish()
    }
}

@MainActor final class BrushInputTests: XCTestCase {
    func testBurstPreservesStrokeStartAndLastPointWithOneUndo() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        let editing = fixture.editing
        editing.brushModel.pointerTool = .paint
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = false
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.brushModel.applyImmediately = true
        editing.beginStroke(fixture.ray(2))
        for x in 3...14 { editing.sampleStroke(fixture.ray(x)) }
        editing.releaseStroke()
        editing.sampleStroke(fixture.ray(15))
        await editing.waitForStroke()
        await editing.waitForAction()
        let column = try await fixture.document.column(ColumnAddress(x: 0, z: 0))
        for x in 2...14 { XCTAssertEqual(column?.sections[0]?.state(x, 15, 2).name, "minecraft:glass") }
        XCTAssertEqual(column?.sections[0]?.state(15, 15, 2).name, "minecraft:stone")
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.brushModel.strokeActive)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await fixture.document.column(ColumnAddress(x: 0, z: 0))
        for x in 2...14 { XCTAssertEqual(restored?.sections[0]?.state(x, 15, 2).name, "minecraft:stone") }
        await editing.finish()
    }

    func testCancelledReadCannotReplaceRestartedStrokePreview() async throws {
        let began = expectation(description: "Old brush read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        let editing = fixture.editing
        editing.brushModel.pointerTool = .paint
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = false
        editing.beginStroke(fixture.ray(2))
        let pending = Task { await editing.waitForStroke() }
        await fulfillment(of: [began], timeout: 2)
        editing.sampleStroke(fixture.ray(4))
        editing.cancelStroke()
        editing.beginStroke(fixture.ray(10))
        editing.releaseStroke()
        await gate.release()
        await pending.value
        await editing.waitForStroke()
        let proposal = try XCTUnwrap(editing.preview)
        XCTAssertEqual(proposal.selection, BlockSelection(BlockPosition(x: 10, y: 15, z: 2), BlockPosition(x: 10, y: 15, z: 2)))
        let status = await fixture.document.status()
        XCTAssertFalse(status.canUndo)
        await editing.finish()
    }

    func testStructureStrokeFillsSparseDragSamplesWithOneUndoAndNoStationaryDuplicates() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        fixture.prepare()
        let editing = fixture.editing
        editing.brushModel.pointerTool = .paint
        editing.placement.spacing = 1
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        editing.sampleStructureStroke(fixture.ray(2))
        editing.sampleStructureStroke(fixture.ray(14))
        editing.releaseStructureStroke(fixture.ray(14))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.label, "Paint structures")
        for x in 2...14 {
            let state = await fixture.state(x)
            XCTAssertEqual(state, "minecraft:glass")
        }
        XCTAssertFalse(editing.placement.drawingStructureStroke)
        XCTAssertTrue(editing.isStamping)
        editing.undo()
        await editing.waitForAction()
        for x in 2...14 {
            let state = await fixture.state(x)
            XCTAssertEqual(state, "minecraft:air")
        }
        editing.redo()
        await editing.waitForAction()
        for x in 2...14 {
            let state = await fixture.state(x)
            XCTAssertEqual(state, "minecraft:glass")
        }
        await editing.finish()
    }

    func testStructureStrokePreviewWaitsForApplyAndCancelKeepsTheDocument() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        fixture.prepare()
        let editing = fixture.editing
        editing.brushModel.pointerTool = .paint
        editing.setApplyImmediately(false)
        editing.placement.spacing = 1
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        editing.releaseStructureStroke(fixture.ray(8))
        await editing.placement.waitForStamping()
        guard case .stamps(let plan) = editing.preview else { return XCTFail("Missing structure stroke preview") }
        XCTAssertEqual(plan.edits.count, 7)
        let untouched = await fixture.document.history()
        XCTAssertTrue(untouched.entries.isEmpty)
        XCTAssertFalse(editing.beginStructureStroke(fixture.ray(10)))
        editing.cancel()
        XCTAssertNil(editing.preview)
        let empty = await fixture.state(2)
        XCTAssertEqual(empty, "minecraft:air")
        editing.paste(stamping: true)
        editing.placement.spacing = 1
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        editing.releaseStructureStroke(fixture.ray(8))
        await editing.placement.waitForStamping()
        editing.apply()
        await editing.waitForAction()
        let history = await fixture.document.history()
        let placed = await fixture.state(8)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(placed, "minecraft:glass")
        await editing.finish()
    }

    func testNewClipboardStartsWithItsOwnSpacingAndAnActiveStampKeepsTheChosenStep() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        fixture.prepare()
        let editing = fixture.editing
        editing.placement.spacing = 1
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(4, 1, 3), palette: [glass], indices: Array(repeating: 0, count: 12), objects: []))
        editing.paste(stamping: true)
        editing.setApplyImmediately(false)
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        XCTAssertEqual(editing.placement.spacing, 4)
        XCTAssertTrue(editing.isStamping)
        editing.releaseStructureStroke(fixture.ray(10))
        await editing.placement.waitForStamping()
        guard case .stamps(let preview) = editing.preview else { return XCTFail("Missing clipboard stroke preview") }
        XCTAssertEqual(preview.edits.map { $0.selection.lower.x }, [2, 6, 10])
        let unchanged = await fixture.document.history()
        XCTAssertTrue(unchanged.entries.isEmpty)
        editing.cancel()
        editing.paste(stamping: true)
        editing.placement.spacing = 6
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        XCTAssertEqual(editing.placement.spacing, 6)
        editing.releaseStructureStroke(fixture.ray(8))
        await editing.placement.waitForStamping()
        guard case .stamps(let spaced) = editing.preview else { return XCTFail("Missing spaced stroke preview") }
        XCTAssertEqual(spaced.edits.map { $0.selection.lower.x }, [2, 8])
        editing.apply()
        await editing.waitForAction()
        let history = await fixture.document.history()
        let placed = await fixture.state(8)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(placed, "minecraft:glass")
        editing.undo()
        await editing.waitForAction()
        let undone = await fixture.state(8)
        XCTAssertEqual(undone, "minecraft:air")
        await editing.finish()
    }

    func testStructureStrokePreservesTypedBlockDataAndGivesEachPassengerTreeFreshIDs() async throws {
        let fixture = try StampInputFixture()
        defer { fixture.remove() }
        fixture.prepare()
        let editing = fixture.editing
        let foreign: NBT = .compound(["Large": .long(9_007_199_254_740_993), "Empty": .list(type: 4, [])])
        let saved: NBT = .compound(["id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(0), "Foreign": foreign])
        let passenger: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([5, 6, 7, 8]), "Foreign": foreign,
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
        ])
        let boat: NBT = .compound([
            "id": .string("minecraft:boat"), "UUID": .ints([1, 2, 3, 4]), "Foreign": foreign,
            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]), "Passengers": .list(type: 10, [passenger]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:chest", properties: [:])],
            indices: [0], objects: [.init(position: .zero, data: saved)], entities: [boat])
        editing.placement.stamp = StampPlacement(clipboard: value, anchor: .zero, predicate: .any, includeAir: true)
        editing.placement.spacing = 1
        editing.brushModel.pointerTool = .paint
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        editing.releaseStructureStroke(fixture.ray(4))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let loaded = try await fixture.document.column(.init(x: 0, z: 0))
        let column = try XCTUnwrap(loaded)
        let objects = column.blockEntities.filter { $0.data["Foreign"] != nil }
        let entities = column.entities.filter { $0.data["Foreign"] != nil }
        XCTAssertEqual(objects.count, 3)
        XCTAssertEqual(entities.count, 6)
        XCTAssertTrue(objects.allSatisfy { $0.data["Foreign"] == foreign })
        XCTAssertTrue(entities.allSatisfy { $0.data["Foreign"] == foreign })
        let ids = entities.compactMap { $0.data["UUID"] }
        XCTAssertEqual(Set(ids).count, 6)
        XCTAssertFalse(ids.contains(.ints([1, 2, 3, 4])))
        XCTAssertFalse(ids.contains(.ints([5, 6, 7, 8])))
        XCTAssertEqual(editing.placement.stamp?.clipboard.objects, value.objects)
        XCTAssertEqual(editing.placement.stamp?.clipboard.entities, value.entities)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await fixture.document.column(.init(x: 0, z: 0))
        XCTAssertFalse(undone?.entities.contains { $0.data["Foreign"] != nil } ?? true)
        editing.redo()
        await editing.waitForAction()
        let redone = try await fixture.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(Set(redone?.entities.compactMap { $0.data["Foreign"] != nil ? $0.data["UUID"] : nil } ?? []), Set(ids))
        await editing.finish()
    }

    func testCancelledStructureStrokeRejectsALateSurfaceRead() async throws {
        let began = expectation(description: "Structure stroke read began")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        fixture.prepare()
        let editing = fixture.editing
        editing.brushModel.pointerTool = .paint
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(2)))
        let pending = Task { await editing.placement.waitForStamping() }
        await fulfillment(of: [began], timeout: 2)
        editing.cancelStroke()
        await gate.release()
        await pending.value
        let status = await fixture.document.status()
        XCTAssertFalse(status.canUndo)
        XCTAssertFalse(editing.placement.drawingStructureStroke)
        XCTAssertNil(editing.preview)
        await editing.finish()
    }

    func testFrozenPlacementIgnoresOldReadAndUsesLatestRestartedTarget() async throws {
        let began = expectation(description: "Old placement read began")
        let moved = expectation(description: "Restarted placement moved")
        let gate = StampReadGate(began: began)
        let fixture = try StampInputFixture(gate: gate)
        defer { fixture.remove() }
        let placement = fixture.editing.placement
        placement.followsCursor = true
        placement.track(fixture.ray(2), anchor: .zero, entityOnly: false) { _ in
            XCTFail("Cancelled placement moved")
        } failed: {
            XCTFail($0.localizedDescription)
        }
        await fulfillment(of: [began], timeout: 2)
        placement.freezePlacement()
        placement.followsCursor = true
        for x in 4...10 {
            placement.track(fixture.ray(x), anchor: .zero, entityOnly: false) { point in
                XCTAssertEqual(point, SIMD3<Double>(10, 16, 2))
                moved.fulfill()
            } failed: {
                XCTFail($0.localizedDescription)
            }
        }
        await gate.release()
        await fulfillment(of: [moved], timeout: 2)
        placement.freezePlacement()
        await fixture.editing.finish()
    }
}

@MainActor private final class StampInputFixture {
    let world: URL
    let document: WorldDocument
    let editing: EditingSession

    init(gate: StampReadGate? = nil) throws {
        world = try makeTestWorld()
        let store = WorldStore(world: world)
        document = WorldDocument(world: world) { address in
            await gate?.wait()
            return try await store.documentSource(address)
        }
        editing = EditingSession(document: document) { _ in }
    }

    func prepare() {
        editing.brushModel.applyImmediately = true
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.showVirtual(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: []), name: "Glass")
        editing.paste(stamping: true)
        editing.placement.spacing = 4
    }

    func ray(_ x: Int) -> BlockRay { BlockRay(origin: SIMD3(Double(x) + 0.5, 30, 2.5), direction: SIMD3(0, -1, 0)) }

    func state(_ x: Int) async -> String {
        let column = try? await document.column(ColumnAddress(x: 0, z: 0))
        return (column?.sections[1]?.state(x, 0, 2) ?? BlockState.air).identifier
    }

    func remove() { try? FileManager.default.removeItem(at: world) }
}

private actor StampReadGate {
    let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    init(began: XCTestExpectation, released: Bool = false) {
        self.began = began
        self.released = released
    }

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
    func arm() { released = false }
}
