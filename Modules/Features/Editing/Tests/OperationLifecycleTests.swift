import Concurrency
import Document
import Editing
import Meshing
import Streaming
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

@MainActor final class OperationLifecycleTests: XCTestCase {
    func testNextAcceptedChangeWaitsForTheExistingWriteCheckpoint() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let operations = EditingOperations(document: WorldDocument(world: root) { _ in nil })
        let gate = EditingOperationGate()
        let trace = Mutex<[String]>([])
        let saving = expectation(description: "Previous save is held")
        let premature = expectation(description: "Change waits for the previous save")
        premature.isInverted = true
        operations.startFile(
            work: {
                trace.withLock { $0.append("write started") }
                saving.fulfill()
                await gate.wait()
                trace.withLock { $0.append("write finished") }
            }, completed: { XCTAssertNil($0) })
        await fulfillment(of: [saving], timeout: 2)
        operations.start(
            kind: .change,
            work: { _, _ in
                if !trace.withLock({ $0.contains("write finished") }) { premature.fulfill() }
                trace.withLock { $0.append("change started") }
                return 1
            }, completed: { XCTAssertEqual(try? $0.get(), 1) })
        await fulfillment(of: [premature], timeout: 0.05)
        await gate.release()
        await operations.waitForAction()
        await operations.waitForAcceptedWrites()
        XCTAssertEqual(trace.withLock { $0 }, ["write started", "write finished", "change started"])
    }

    func testFilePreparationIsCancelledButAcceptedWritesFinishOnCancelOrRetire() async throws {
        for retire in [false, true] {
            for kind in [EditingOperations.FileKind.preparation, .write] {
                let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let operations = EditingOperations(document: WorldDocument(world: world) { _ in nil })
                let pool = WorkPool(name: "Held file operation", count: 1)
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let started = expectation(description: "File operation held")
                let finished = Mutex(false)
                var cancelled = false
                var delivered = false
                operations.startFile(
                    kind: kind,
                    work: {
                        do {
                            try await pool.runCancellable { check in
                                started.fulfill()
                                release.wait()
                                try check()
                                finished.withLock { $0 = true }
                            }
                        } catch is CancellationError {
                            cancelled = true
                            throw CancellationError()
                        }
                    },
                    completed: { error in
                        delivered = true
                        XCTAssertFalse(retire, "A retired operation published a result")
                        XCTAssertEqual(error.map { $0 is CancellationError } ?? false, kind == .preparation)
                    })
                await fulfillment(of: [started], timeout: 5)
                if retire { operations.retire() } else { operations.cancelPreparation() }
                if kind == .preparation {
                    await operations.settle()
                    XCTAssertTrue(cancelled)
                    XCTAssertFalse(finished.withLock { $0 })
                    release.signal()
                } else {
                    XCTAssertTrue(operations.fileBusy)
                    release.signal()
                    await operations.settle()
                    XCTAssertFalse(cancelled)
                    XCTAssertTrue(finished.withLock { $0 })
                }
                XCTAssertFalse(operations.fileBusy)
                XCTAssertEqual(delivered, !retire)
            }
        }
    }

    func testWaitingForPreparationAlsoWaitsForTheChangeItSubmits() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world) { _ in nil }
        let operations = EditingOperations(document: document)
        let gate = EditingOperationGate()
        let changing = expectation(description: "Prepared change started")
        var received = false
        var finished = false
        operations.start(kind: .preparation, work: { _, _ in 7 }) { result in
            XCTAssertEqual(try? result.get(), 7)
            operations.start(
                kind: .change,
                work: { _, _ in
                    changing.fulfill()
                    await gate.wait()
                    return 8
                }
            ) { result in
                XCTAssertEqual(try? result.get(), 8)
                received = true
            }
        }
        let waiting = Task {
            await operations.waitForAction()
            finished = true
        }
        await fulfillment(of: [changing], timeout: 3)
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
        let document = WorldDocument(world: world) { _ in nil }
        let operations = EditingOperations(document: document)
        let gate = EditingOperationGate()
        let preparing = expectation(description: "Preparation started")
        let changed = Mutex(false)
        var cancelled = false
        operations.start(
            kind: .preparation,
            work: { _, _ in
                preparing.fulfill()
                await gate.wait()
                return 7
            }
        ) { result in
            if case .failure(let error) = result { cancelled = error is CancellationError }
            if case .success = result {
                operations.start(kind: .change, work: { _, _ in changed.withLock { $0 = true } }) { _ in }
            }
        }
        await fulfillment(of: [preparing], timeout: 3)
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
        let document = WorldDocument(world: world) { _ in nil }
        let operations = EditingOperations(document: document)
        let started = Mutex(false)
        var cancelled = false
        operations.start(
            kind: .change,
            work: { _, _ in
                started.withLock { $0 = true }
                return true
            }
        ) { result in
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
        let document = WorldDocument(world: world) { _ in nil }
        let operations = EditingOperations(document: document)
        let started = Mutex(false)
        operations.start(
            kind: .change,
            work: { _, _ in
                started.withLock { $0 = true }
                return true
            }
        ) { _ in XCTFail("A retired change was delivered") }
        operations.retire()
        await operations.waitForAction()
        XCTAssertFalse(started.withLock { $0 })
    }

    func testRetiredPreparationCannotReturnAPreviewOrStartAnotherOperation() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = WorldDocument(world: world) { _ in nil }
        let operations = EditingOperations(document: document)
        let gate = EditingOperationGate()
        var received = false
        let started = Mutex(false)
        operations.start(
            kind: .preparation,
            work: { _, _ in
                await gate.wait()
                return true
            }
        ) { _ in received = true }
        operations.retire()
        operations.start(
            kind: .change,
            work: { _, _ in
                started.withLock { $0 = true }
                return true
            }
        ) { _ in }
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
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let began = expectation(description: "Delivering accepted change")
        let gate = EditingOperationGate()
        let editing = EditingSession(document: document) { _ in
            began.fulfill()
            await gate.wait()
        }
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.choose(point, extending: false)
        editing.materialModel.blockIdentifier = "minecraft:glass"
        editing.propose(erase: false)
        editing.apply()
        await fulfillment(of: [began], timeout: 3)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.documentRevision, 1)
        XCTAssertNotNil(editing.preview)
        XCTAssertNotNil(editing.presentedPreview)
        XCTAssertEqual(editing.statusModel.history.cursor, 1)
        XCTAssertTrue(editing.statusModel.message.contains("1 block"))
        XCTAssertFalse(editing.statusModel.message.contains("Unsaved changes"))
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
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let bounds = BlockSelection(point, point)
        let document = WorldDocument(world: world, bounds: bounds) { try await store.documentSource($0) }
        _ = try await document.fill(bounds, with: BlockState.air, id: UUID())
        let changed = await document.presentation()
        XCTAssertEqual(changed.status.revision, 1)
        XCTAssertTrue(changed.status.isDirty)
        XCTAssertEqual(changed.history.cursor, 1)
        XCTAssertEqual(changed.bounds, bounds)
        _ = try await document.undo(id: UUID())
        let undone = await document.presentation()
        XCTAssertEqual(undone.status.revision, 2)
        XCTAssertFalse(undone.status.isDirty)
        XCTAssertEqual(undone.history.cursor, 0)
        XCTAssertEqual(undone.history.entries.count, 1)
    }

    func testRepeatedFinishingDrainsTheSamePreviewCleanup() async throws {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let gate = EditingOperationGate()
        let clearing = expectation(description: "Preview cleanup held")
        defer { Task { await gate.release() } }
        let calls = Mutex(0)
        let editing = EditingSession(
            document: WorldDocument(world: world) { _ in nil },
            showPreview: { geometry in
                XCTAssertNil(geometry)
                let count = calls.withLock {
                    $0 += 1
                    return $0
                }
                if count == 1 { clearing.fulfill() }
                await gate.wait()
                return nil
            }
        ) { _ in }
        await editing.finish(drainRendering: false)
        await fulfillment(of: [clearing], timeout: 5)
        let held = Mutex(true)
        let premature = expectation(description: "Draining waits for the existing preview cleanup")
        premature.isInverted = true
        let draining = Task {
            await editing.finish()
            if held.withLock({ $0 }) { premature.fulfill() }
        }
        await fulfillment(of: [premature], timeout: 0.05)
        held.withLock { $0 = false }
        await gate.release()
        await draining.value
        await editing.finish()
        XCTAssertEqual(calls.withLock { $0 }, 1)
    }
}

private actor EditingOperationGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { if !released { await withCheckedContinuation { waiters.append($0) } } }
    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }
}
