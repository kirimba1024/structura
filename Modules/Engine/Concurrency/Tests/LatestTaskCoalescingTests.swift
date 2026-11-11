import Concurrency
import XCTest

@MainActor final class LatestTaskCoalescingTests: XCTestCase {
    func testRunningPreviewCompletesBeforeOnlyTheNewestPendingPreview() async {
        let work = LatestTask()
        let gate = PreviewGate()
        let began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start(coalescing: true) { ticket in
            began.fulfill()
            await gate.wait()
            if work.accepts(ticket) { values.append(0) }
        }
        await fulfillment(of: [began], timeout: 2)
        for value in 1...100 { work.start(coalescing: true) { ticket in if work.accepts(ticket) { values.append(value) } } }
        await gate.release()
        await work.wait()
        XCTAssertEqual(values, [0, 100])
        XCTAssertFalse(work.running)
    }

    func testCancelRejectsActiveAndPendingResultsWithoutErasingReplacement() async {
        let work = LatestTask()
        let gate = PreviewGate()
        let began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start(coalescing: true) { ticket in
            began.fulfill()
            await gate.wait()
            if work.accepts(ticket) { values.append(0) }
        }
        await fulfillment(of: [began], timeout: 2)
        work.start(coalescing: true) { _ in values.append(1) }
        work.cancel()
        work.start { _ in values.append(2) }
        await gate.release()
        await work.wait()
        XCTAssertEqual(values, [2])
    }

    func testCancellingAWaiterDoesNotWaitForOrCancelTheProducer() async {
        let work = LatestTask()
        let gate = PreviewGate()
        let began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start { ticket in
            began.fulfill()
            await gate.wait()
            if work.accepts(ticket) { values.append(1) }
        }
        await fulfillment(of: [began], timeout: 2)
        let waiting = expectation(description: "Waiting for preview")
        let cancelled = expectation(description: "Wait cancelled")
        let waiter = Task {
            waiting.fulfill()
            do {
                try await work.waitCancellable()
                XCTFail("Cancelled wait completed")
            } catch is CancellationError { cancelled.fulfill() } catch { XCTFail("Unexpected error: \(error)") }
        }
        await fulfillment(of: [waiting], timeout: 2)
        let remaining = Task { try await work.waitCancellable() }
        waiter.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertTrue(work.running)
        XCTAssertTrue(values.isEmpty)
        await gate.release()
        await work.wait()
        await waiter.value
        let result = await remaining.result
        if case .failure(let error) = result { XCTFail("Other waiter failed: \(error)") }
        XCTAssertEqual(values, [1])
    }

    func testCancellableWaitIncludesTheLatestPendingPreview() async throws {
        let work = LatestTask()
        let gate = PreviewGate()
        let began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start(coalescing: true) { _ in
            began.fulfill()
            await gate.wait()
            values.append(0)
        }
        await fulfillment(of: [began], timeout: 2)
        let waiter = Task {
            try await work.waitCancellable()
            return values
        }
        for value in 1...100 { work.start(coalescing: true) { _ in values.append(value) } }
        await gate.release()
        let result = try await waiter.value
        XCTAssertEqual(result, [0, 100])
        XCTAssertFalse(work.running)
    }

    func testCancellingTheProducerReleasesItsWaiterBeforeTheOldResultArrives() async {
        let work = LatestTask()
        let gate = PreviewGate()
        let began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start { ticket in
            began.fulfill()
            await gate.wait()
            if work.accepts(ticket) { values.append(0) }
        }
        let old = work.task
        await fulfillment(of: [began], timeout: 2)
        let waiting = expectation(description: "Waiting for preview")
        let cancelled = expectation(description: "Wait cancelled")
        let waiter = Task {
            waiting.fulfill()
            do {
                try await work.waitCancellable()
                XCTFail("Cancelled preview completed")
            } catch is CancellationError { cancelled.fulfill() } catch { XCTFail("Unexpected error: \(error)") }
        }
        await fulfillment(of: [waiting], timeout: 2)
        work.cancel()
        work.start { _ in values.append(1) }
        await fulfillment(of: [cancelled], timeout: 2)
        await work.wait()
        await gate.release()
        await old?.value
        await waiter.value
        XCTAssertEqual(values, [1])
    }
}

private actor PreviewGate {
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func release() {
        continuation?.resume()
        continuation = nil
    }
}
