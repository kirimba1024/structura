import Concurrency
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DocumentOpenRequestTests: XCTestCase {
    func testCancelledPreparationRejectsLateProgressAndFailure() async {
        let request = DocumentOpenRequest(name: "Old world")
        let started = expectation(description: "Preparing the old scene")
        let gate = ExecutionGate()
        request.start {
            request.update(LoadingStep(title: "Preparing the view"))
            started.fulfill()
            await gate.wait()
            request.update(LoadingStep(title: "Late progress"))
            request.fail(DocumentOpenFailure(name: request.name, error: WorldError.invalid("Late failure"), retry: {}))
        }
        await fulfillment(of: [started], timeout: 2)
        request.cancel()
        let replacement = DocumentOpenRequest(name: "New world")
        await gate.release()
        await request.wait()
        XCTAssertNil(request.stage)
        XCTAssertNil(request.failure)
        XCTAssertEqual(request.loading.snapshot.step.title, "Preparing the view")
        XCTAssertEqual(replacement.stage, "Reading world…")
        XCTAssertNil(replacement.failure)
    }

    func testReadySceneStillWaitsForItsRemainingWork() async {
        let request = DocumentOpenRequest(name: "World")
        let ready = expectation(description: "The scene is ready")
        let gate = ExecutionGate()
        var finished = false
        request.start {
            request.finishPreparation()
            ready.fulfill()
            await gate.wait()
            finished = true
        }
        await fulfillment(of: [ready], timeout: 2)
        XCTAssertNil(request.stage)
        let premature = expectation(description: "Opening must wait for remaining work")
        premature.isInverted = true
        let waiting = Task {
            await request.wait()
            if !finished { premature.fulfill() }
        }
        await fulfillment(of: [premature], timeout: 0.02)
        await gate.release()
        await waiting.value
        XCTAssertTrue(finished)
    }

    func testFailureKeepsItsStageUntilRecoveryFinishes() async {
        for dismiss in [false, true] {
            let request = DocumentOpenRequest(name: "Regions.litematic")
            let failed = expectation(description: "Failure awaits a region choice")
            let gate = ExecutionGate()
            request.start {
                request.fail(DocumentOpenFailure(name: request.name, error: WorldError.unsupportedStructureFormat, retry: {}))
                failed.fulfill()
                await gate.wait()
            }
            await fulfillment(of: [failed], timeout: 2)
            XCTAssertNotNil(request.failure)
            if dismiss { request.dismissFailure() }
            XCTAssertNotNil(request.stage)
            await gate.release()
            await request.wait()
            XCTAssertNil(request.stage)
            XCTAssertEqual(request.failure == nil, dismiss)
        }
    }

    func testRetryCoalescesConfirmationAndRejectsItsLateAnswer() async {
        for dismiss in [false, true] {
            let request = DocumentOpenRequest(name: "Missing world")
            var retries = 0
            request.fail(DocumentOpenFailure(name: request.name, error: WorldError.invalid("Unavailable"), retry: { retries += 1 }))
            request.finishPreparation()
            let confirming = expectation(description: "Retry awaits confirmation")
            let gate = ExecutionGate()
            var confirmations = 0
            for _ in 0..<2 {
                request.retry {
                    confirmations += 1
                    confirming.fulfill()
                    await gate.wait()
                    return true
                }
            }
            await fulfillment(of: [confirming], timeout: 2)
            if dismiss { request.dismissFailure() } else { request.cancel() }
            await gate.release()
            await request.waitForRetry()
            XCTAssertEqual(confirmations, 1)
            XCTAssertEqual(retries, 0)
        }
    }
}
