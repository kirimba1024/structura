import XCTest
import Synchronization
@testable import Structura

@MainActor final class OperationLifecycleTests: XCTestCase {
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

    func testAcceptedStatusIsVisibleWhileSceneDeliveryIsStillPending() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let began = expectation(description: "Delivering accepted change"),gate = ExecutionGate()
        let editing = EditingSession(document: document) { _ in began.fulfill(); await gate.wait() }
        let point = BlockPosition(x: 1,y: 1,z: 1)
        editing.choose(point,extending: false)
        editing.materialIndex = 4
        editing.propose(erase: false)
        editing.apply()
        await fulfillment(of: [began],timeout: 3)
        XCTAssertTrue(editing.isDirty)
        XCTAssertEqual(editing.documentRevision,1)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.history.cursor,1)
        XCTAssertTrue(editing.message.contains("Unsaved changes"))
        await gate.release()
        await editing.waitForAction()
        await editing.finish()
    }

    func testDocumentPresentationHasOneRevisionForStatusHistoryAndBounds() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let point = BlockPosition(x: 1,y: 1,z: 1),bounds = BlockSelection(point,point)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft")),bounds: bounds) { try await store.documentSource($0) }
        try await document.restore()
        _ = try await document.fill(bounds,with: BlockFill.air,id: UUID())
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
