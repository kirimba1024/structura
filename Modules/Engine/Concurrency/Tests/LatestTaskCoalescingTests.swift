import Concurrency
import XCTest

@MainActor final class LatestTaskCoalescingTests: XCTestCase {
    func testRunningPreviewCompletesBeforeOnlyTheNewestPendingPreview() async {
        let work = LatestTask(),gate = PreviewGate(),began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start(coalescing: true) { ticket in
            began.fulfill(); await gate.wait()
            if work.accepts(ticket) { values.append(0) }
        }
        await fulfillment(of: [began],timeout: 2)
        for value in 1...100 { work.start(coalescing: true) { ticket in if work.accepts(ticket) { values.append(value) } } }
        await gate.release(); await work.wait()
        XCTAssertEqual(values,[0,100])
        XCTAssertFalse(work.running)
    }

    func testCancelRejectsActiveAndPendingResultsWithoutErasingReplacement() async {
        let work = LatestTask(),gate = PreviewGate(),began = expectation(description: "Active preview")
        var values: [Int] = []
        work.start(coalescing: true) { ticket in
            began.fulfill(); await gate.wait()
            if work.accepts(ticket) { values.append(0) }
        }
        await fulfillment(of: [began],timeout: 2)
        work.start(coalescing: true) { _ in values.append(1) }
        work.cancel()
        work.start { _ in values.append(2) }
        await gate.release(); await work.wait()
        XCTAssertEqual(values,[2])
    }
}

private actor PreviewGate {
    private var continuation: CheckedContinuation<Void,Never>?
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func release() { continuation?.resume(); continuation = nil }
}
