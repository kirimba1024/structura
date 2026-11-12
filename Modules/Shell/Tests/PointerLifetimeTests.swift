import CoreGraphics
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Shell
@testable import WorldModel

@MainActor final class PointerLifetimeTests: XCTestCase {
    func testCreatureVisibilityInvalidatesAStationaryHover() {
        let visible = HoverKey(
            camera: CameraPresentation(FlightCamera()), pointer: .zero, revision: 1, selecting: true, option: false, stamping: false, following: false,
            preview: 1)
        var hidden = visible
        hidden.showsCreatures = false
        XCTAssertNotEqual(visible, hidden)
    }

    func testMissingPointerDoesNotInvalidateTheSameHoverRequest() {
        let camera = CameraPresentation(FlightCamera())
        let first = HoverKey(camera: camera, pointer: nil, revision: 1, selecting: true, option: false, stamping: false, following: false, preview: 1)
        let second = HoverKey(camera: camera, pointer: nil, revision: 1, selecting: true, option: false, stamping: false, following: false, preview: 1)
        XCTAssertEqual(first, second)
    }

    func testAdjacentLargeDocumentAndPreviewRevisionsKeepSeparateHoverRequests() {
        let revision: UInt64 = 1 << 53
        let camera = CameraPresentation(FlightCamera())
        let first = HoverKey(
            camera: camera, pointer: .zero, revision: revision, selecting: true, option: false, stamping: false, following: false, preview: revision)
        let document = HoverKey(
            camera: camera, pointer: .zero, revision: revision + 1, selecting: true, option: false, stamping: false, following: false, preview: revision)
        let preview = HoverKey(
            camera: camera, pointer: .zero, revision: revision, selecting: true, option: false, stamping: false, following: false, preview: revision + 1)
        XCTAssertNotEqual(first, document)
        XCTAssertNotEqual(first, preview)
    }

    func testBrushTargetsAndExpressionsInvalidateAStationaryViewportHover() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        func key() -> HoverKey {
            HoverKey(
                camera: CameraPresentation(FlightCamera()), pointer: .zero, revision: 1, selecting: false,
                option: false, stamping: false, following: false, preview: 1,
                brushInput: editing.brushEditInput(for: editing.brushModel.pointerTool))
        }
        let changes: [() -> Void] = [
            { editing.brushModel.pointerTool = .erase },
            { editing.brushModel.eraseBlocks = false },
            { editing.brushModel.eraseCreatures = true },
            { editing.brushModel.eraseItems = true },
            { editing.materialModel.filterExpression = "solid" },
            { editing.materialModel.mixture = "stone;gold_block" },
            { editing.materialModel.mixtureSeed += 1 },
            { editing.materialModel.gradient = "X" },
        ]
        for change in changes {
            let before = key()
            change()
            XCTAssertNotEqual(key(), before)
        }
        await fixture.session.shutdown()
    }

    func testFocusLossRejectsThePendingWorldPick() async throws { try await pendingPick(additional: false, transition: { $0.releaseInput() }) }
    func testLookingRejectsThePendingWorldPick() async throws { try await pendingPick(additional: false, transition: { $0.startLooking() }) }
    func testTabRejectsThePendingWorldPick() async throws { try await pendingPick(additional: false, transition: { $0.toggleLook() }) }
    func testToolsRejectsThePendingPlayerAwarePick() async throws { try await pendingPick(additional: true, transition: { $0.openTools(.files) }) }
    func testReplacementRejectsThePendingPlayerAwarePick() async throws { try await pendingPick(additional: true, transition: { $0.openReplacement() }) }
    func testReplacementRejectsThePendingWorldPick() async throws { try await pendingPick(additional: false, transition: { $0.openReplacement() }) }

    private func pendingPick(additional: Bool, transition: (DocumentSession) -> Void) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let chosen = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(chosen, extending: false)
        session.startSelecting()
        let began = expectation(description: "Picking reached entity geometry")
        let gate = PointerReadGate(began: began)
        var ray = fixture.ray(2.1)
        ray.entityShape = { _ in
            await gate.read()
            return nil
        }
        if additional { ray.additionalEntities = try WorldEntity.read(.list(type: 10, [try XCTUnwrap(fixture.value.entities?.first)])) }
        session.pickTarget(ray, extending: false)
        let pending = additional ? nil : editing.selectionModel.picking.task
        await fulfillment(of: [began], timeout: 3)
        transition(session)
        await gate.release()
        await pending?.value
        await session.scenePlayer.waitUntilIdle()
        XCTAssertEqual(editing.selection?.lower, chosen)
        XCTAssertNil(editing.selectedEntity)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testClearRejectsThePendingEntityDragActivation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        let began = expectation(description: "Drag reached entity geometry")
        let gate = PointerReadGate(began: began)
        var ray = fixture.ray(2.1)
        ray.entityShape = { _ in
            await gate.read()
            return nil
        }
        session.entityDrag.begin(ray, editing: editing, session: session)
        await fulfillment(of: [began], timeout: 3)
        session.clearSelection()
        await gate.release()
        await session.entityDrag.waitUntilIdle()
        XCTAssertNil(editing.selection)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertFalse(session.entityTransform.enabled)
        await session.shutdown()
    }

    func testClearRejectsThePendingBlockMotion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.blockTransform.move(.init(x: 10, y: 1, z: 5), in: editing)
        session.clearSelection()
        await editing.blockTransform.waitUntilIdle()
        XCTAssertNil(editing.selection)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testMoveAndRotateBeforeTheQueueRunsKeepBothChangesAndOneUndo() async throws {
        try await combinedMotion(rotationFirst: true)
    }

    func testRotateAndMoveBeforeTheQueueRunsKeepBothChangesAndOneUndo() async throws {
        try await combinedMotion(rotationFirst: false)
    }

    private func combinedMotion(rotationFirst: Bool) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = BlockPosition(x: 4, y: 1, z: 5)
        let target = BlockPosition(x: 10, y: 1, z: 5)
        editing.select(BlockSelection(source, .init(x: 5, y: 1, z: 5)))
        let request = try XCTUnwrap(editing.selectionRequest)
        let captured = try await editing.document.readSelection(request)
        if rotationFirst { editing.blockTransform.rotate(1, in: editing) }
        editing.blockTransform.move(target, in: editing)
        if !rotationFirst { editing.blockTransform.rotate(1, in: editing) }
        await editing.blockTransform.waitUntilIdle()
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.origin, target)
        let rotated = try captured.value.transformed(BlockTransform(axis: .y, mirror: false))
        XCTAssertEqual(plan.clipboard.size, rotated.size)
        XCTAssertEqual(plan.clipboard.indices, rotated.indices)
        XCTAssertEqual(plan.clipboard.objects, rotated.objects)
        XCTAssertEqual(editing.blockTransform.turns, 1)
        editing.brushModel.applyImmediately = true
        editing.blockTransform.finish(in: editing)
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(request)
        XCTAssertEqual(restored.value.indices, captured.value.indices)
        XCTAssertEqual(restored.value.objects, captured.value.objects)
        await fixture.session.shutdown()
    }

    func testNewSelectionDoesNotInheritThePreviousMoveOrRotation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.blockTransform.move(.init(x: 10, y: 1, z: 5), in: editing)
        editing.blockTransform.rotate(1, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let chosen = BlockPosition(x: 3, y: 0, z: 3)
        editing.choose(chosen, extending: false)
        editing.blockTransform.rotate(1, in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertEqual(editing.preview?.placement?.origin, chosen)
        XCTAssertEqual(editing.blockTransform.turns, 1)
        editing.cancel()
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.session.shutdown()
    }
}

private actor PointerReadGate {
    private let began: XCTestExpectation
    private var opened = false
    private var waiter: CheckedContinuation<Void, Never>?
    init(began: XCTestExpectation) { self.began = began }
    func read() async {
        guard !opened else { return }
        await withCheckedContinuation {
            waiter = $0
            began.fulfill()
        }
    }
    func release() {
        opened = true
        waiter?.resume()
        waiter = nil
    }
}
