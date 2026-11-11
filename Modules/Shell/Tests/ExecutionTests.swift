import Concurrency
import Meshing
import Voxel
import XCTest

@testable import Concurrency

final class ExecutionTests: XCTestCase {
    func testCancelledQueueReleasesItsInputBeforeTheBusyWorkerFinishes() async throws {
        let pool = WorkPool(name: "Input lifetime", count: 1)
        let began = expectation(description: "Worker occupied")
        let released = expectation(description: "Queued input released")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task {
            try await pool.run {
                began.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [began], timeout: 3)
        var input: ExecutionInput? = ExecutionInput(released: released)
        weak let retained = input
        let queued = Task { [input = input!] in try await pool.run { input.use() } }
        input = nil
        for _ in 0..<300 where pool.outstanding < 2 { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(pool.outstanding, 2)
        XCTAssertNotNil(retained)
        queued.cancel()
        do {
            _ = try await queued.value
            XCTFail("Cancelled work returned a value")
        } catch is CancellationError {}
        await fulfillment(of: [released], timeout: 2)
        XCTAssertNil(retained)
        gate.signal()
        _ = try await busy.value
        _ = try await pool.run { true }
    }

    @MainActor func testLateCompletionCannotPublishOrClearTheNewRequest() async {
        let scope = LatestTask()
        let old = ExecutionGate()
        let next = ExecutionGate()
        var value = 0
        scope.start { ticket in
            await old.wait()
            if scope.accepts(ticket) { value = 1 }
        }
        let first = scope.task
        scope.start { ticket in
            await next.wait()
            if scope.accepts(ticket) { value = 2 }
        }
        await old.release()
        await first?.value
        XCTAssertEqual(value, 0)
        XCTAssertTrue(scope.running)
        await next.release()
        await scope.wait()
        XCTAssertEqual(value, 2)
        XCTAssertFalse(scope.running)
    }

    @MainActor func testDroppingARequestOwnerCancelsItsTask() async {
        let gate = ExecutionGate()
        var scope: LatestTask? = LatestTask()
        scope?.start { _ in await gate.wait() }
        let task = scope?.task
        weak let owner = scope
        scope = nil
        XCTAssertNil(owner)
        XCTAssertTrue(task?.isCancelled ?? false)
        await gate.release()
        await task?.value
    }
}

private final class ExecutionInput: Sendable {
    let released: XCTestExpectation
    init(released: XCTestExpectation) { self.released = released }
    deinit { released.fulfill() }
    func use() -> Int { 1 }
}

actor ExecutionGate {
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
