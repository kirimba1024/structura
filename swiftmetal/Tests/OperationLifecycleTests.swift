import XCTest
import Synchronization
@testable import Structura

@MainActor final class OperationLifecycleTests: XCTestCase {
    func testWaitingForPreparationAlsoWaitsForTheChangeItSubmits() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { _ in nil }
        let operations = EditingOperations(document: document),gate = ExecutionGate()
        let changing = expectation(description: "Prepared change started")
        var received = false,finished = false
        operations.start(kind: .preparation,work: { _,_ in 7 }) { result in
            XCTAssertEqual(try? result.get(),7)
            operations.start(kind: .change,work: { _,_ in
                changing.fulfill()
                await gate.wait()
                return 8
            }) { result in
                XCTAssertEqual(try? result.get(),8)
                received = true
            }
        }
        let waiting = Task { await operations.waitForAction(); finished = true }
        await fulfillment(of: [changing],timeout: 3)
        XCTAssertTrue(operations.busy)
        XCTAssertFalse(finished)
        XCTAssertFalse(received)
        await gate.release()
        await waiting.value
        XCTAssertTrue(received)
        XCTAssertTrue(finished)
        XCTAssertFalse(operations.busy)
    }

    func testCancellingPreparationPreventsItsSubmittedChange() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { _ in nil }
        let operations = EditingOperations(document: document),gate = ExecutionGate()
        let preparing = expectation(description: "Preparation started")
        let changed = Mutex(false)
        var cancelled = false
        operations.start(kind: .preparation,work: { _,_ in
            preparing.fulfill()
            await gate.wait()
            return 7
        }) { result in
            if case .failure(let error) = result { cancelled = error is CancellationError }
            if case .success = result {
                operations.start(kind: .change,work: { _,_ in changed.withLock { $0 = true } }) { _ in }
            }
        }
        await fulfillment(of: [preparing],timeout: 3)
        _ = await operations.cancel(try XCTUnwrap(operations.active?.id))
        await gate.release()
        await operations.waitForAction()
        XCTAssertTrue(cancelled)
        XCTAssertFalse(changed.withLock { $0 })
        XCTAssertFalse(operations.busy)
    }

    func testCancelBeforeTheChangeStartsCannotAcceptItLater() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { _ in nil }
        try await document.restore()
        let operations = EditingOperations(document: document),started = Mutex(false)
        var cancelled = false
        operations.start(kind: .change,work: { _,_ in started.withLock { $0 = true }; return true }) { result in
            if case .failure(let error) = result { cancelled = error is CancellationError }
        }
        _ = await operations.cancel(try XCTUnwrap(operations.active?.id))
        await operations.waitForAction()
        XCTAssertTrue(cancelled)
        XCTAssertFalse(started.withLock { $0 })
        XCTAssertFalse(operations.busy)
    }

    func testRetirementStopsAChangeThatHasNotStarted() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { _ in nil }
        try await document.restore()
        let operations = EditingOperations(document: document),started = Mutex(false)
        operations.start(kind: .change,work: { _,_ in started.withLock { $0 = true }; return true }) { _ in XCTFail("A retired change was delivered") }
        operations.retire()
        await operations.waitForAction()
        XCTAssertFalse(started.withLock { $0 })
    }

    func testRetiredPreparationCannotReturnAPreviewOrStartAnotherOperation() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { _ in nil }
        try await document.restore()
        let operations = EditingOperations(document: document),gate = ExecutionGate()
        var received = false
        let started = Mutex(false)
        operations.start(kind: .preparation,work: { _,_ in await gate.wait(); return true }) { _ in received = true }
        operations.retire()
        operations.start(kind: .change,work: { _,_ in started.withLock { $0 = true }; return true }) { _ in }
        await gate.release()
        await operations.waitForAction()
        XCTAssertFalse(received)
        XCTAssertFalse(started.withLock { $0 })
        XCTAssertTrue(operations.retired)
        XCTAssertTrue(operations.busy)
    }

    func testAcceptedStatusAndPreviewStayVisibleWhileSceneDeliveryIsPending() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let began = expectation(description: "Delivering accepted change"),gate = ExecutionGate()
        let editing = EditingSession(document: document) { _ in began.fulfill(); await gate.wait() }
        let point = BlockPosition(x: 1,y: 1,z: 1)
        editing.choose(point,extending: false)
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.propose(erase: false)
        editing.apply()
        await fulfillment(of: [began],timeout: 3)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.documentRevision,1)
        XCTAssertNotNil(editing.preview)
        XCTAssertNotNil(editing.presentedPreview)
        XCTAssertEqual(editing.statusModel.history.cursor,1)
        XCTAssertTrue(editing.statusModel.message.contains("Unsaved changes"))
        await gate.release()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.presentedPreview)
        XCTAssertFalse(editing.busy)
        await editing.finish()
    }

    func testDocumentPresentationHasOneRevisionForStatusHistoryAndBounds() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let point = BlockPosition(x: 1,y: 1,z: 1),bounds = BlockSelection(point,point)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft")),bounds: bounds) { try await store.documentSource($0) }
        try await document.restore()
        _ = try await document.fill(bounds,with: BlockState.air,id: UUID())
        let changed = await document.presentation()
        XCTAssertEqual(changed.status.revision,1)
        XCTAssertTrue(changed.status.isDirty)
        XCTAssertEqual(changed.history.cursor,1)
        XCTAssertEqual(changed.bounds,bounds)
        _ = try await document.undo(id: UUID())
        let undone = await document.presentation()
        XCTAssertEqual(undone.status.revision,2)
        XCTAssertFalse(undone.status.isDirty)
        XCTAssertEqual(undone.history.cursor,0)
        XCTAssertEqual(undone.history.entries.count,1)
    }
}
