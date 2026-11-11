import Concurrency
import XCTest

@testable import Shell

@MainActor final class DataEditorWorkLifetimeTests: XCTestCase {
    func testRetirementRejectsStaleControlsAndLatePublication() async {
        let work = DataEditorWork()
        let gate = ExecutionGate()
        let started = expectation(description: "Data operation started")
        let finished = expectation(description: "Retired data operation finished")
        var published = false
        XCTAssertTrue(
            work.accept { ticket in
                started.fulfill()
                await gate.wait()
                if work.acceptsAcceptance(ticket) { published = true }
                finished.fulfill()
            })
        await fulfillment(of: [started], timeout: 2)
        work.retire()
        XCTAssertFalse(work.accept { _ in XCTFail("A retired owner accepted a stale control") })
        XCTAssertFalse(work.accepting)
        await gate.release()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertFalse(published)
        XCTAssertTrue(work.retired)
    }

    func testDocumentCancellationAllowsReuseWithoutTheOldCompletionClearingNewWork() async {
        let work = DataEditorWork()
        let firstGate = ExecutionGate()
        let secondGate = ExecutionGate()
        let firstStarted = expectation(description: "Previous document operation started")
        let firstFinished = expectation(description: "Previous document operation finished")
        let secondStarted = expectation(description: "Current document operation started")
        XCTAssertTrue(
            work.accept { ticket in
                firstStarted.fulfill()
                await firstGate.wait()
                XCTAssertFalse(work.acceptsAcceptance(ticket))
                firstFinished.fulfill()
            })
        await fulfillment(of: [firstStarted], timeout: 2)
        work.cancel()
        XCTAssertTrue(
            work.accept { ticket in
                secondStarted.fulfill()
                await secondGate.wait()
                XCTAssertTrue(work.acceptsAcceptance(ticket))
            })
        await fulfillment(of: [secondStarted], timeout: 2)
        await firstGate.release()
        await fulfillment(of: [firstFinished], timeout: 2)
        XCTAssertTrue(work.accepting)
        await secondGate.release()
        await work.waitForAcceptance()
        XCTAssertFalse(work.accepting)
        XCTAssertFalse(work.retired)
    }
}
