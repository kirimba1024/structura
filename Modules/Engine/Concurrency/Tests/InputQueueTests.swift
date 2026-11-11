import XCTest

@testable import Concurrency

@MainActor package final class InputQueueTests: XCTestCase {
    package func testBurstKeepsOnlyTheLatestMotion() async {
        let input = InputQueue<Int>()
        let values = InputValues()
        for value in 1...100 { input.send(value, process: values.process) }
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [100])
        XCTAssertFalse(input.running)
    }

    package func testMotionDuringSlowProcessingDoesNotOverlapAndKeepsTheLatest() async {
        let began = expectation(description: "First input started")
        let gate = InputGate(began)
        let input = InputQueue<Int>()
        let values = InputValues()
        let process: @MainActor (Int, Bool, InputQueue<Int>.Ticket) async -> Void = { value, ordered, ticket in
            if value == 1 { await gate.wait() }
            await values.process(value, ordered, ticket)
        }
        input.send(1, process: process)
        await fulfillment(of: [began], timeout: 2)
        for value in 2...100 { input.send(value, process: process) }
        XCTAssertTrue(values.values.isEmpty)
        await gate.release()
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [1, 100])
    }

    package func testEachAcceptedInputKeepsItsOwnHandler() async {
        let began = expectation(description: "First input started")
        let gate = InputGate(began)
        let input = InputQueue<Int>()
        let values = InputValues()
        input.send(1) { value, ordered, ticket in
            await gate.wait()
            await values.process(value, ordered, ticket)
        }
        await fulfillment(of: [began], timeout: 2)
        input.send(2, ordered: true) { value, ordered, ticket in
            await values.process(value + 10, ordered, ticket)
        }
        input.send(3) { value, ordered, ticket in
            await values.process(value + 100, ordered, ticket)
        }
        input.send(4) { value, ordered, ticket in
            await values.process(value + 1000, ordered, ticket)
        }
        await gate.release()
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [1, 12, 1004])
        XCTAssertEqual(values.ordered, [false, true, false])
    }

    package func testLatestExplicitCompletionRunsOnceAndRejectedClickCannotReplaceIt() async {
        let input = InputQueue<Int>(orderedCapacity: 2)
        let values = InputValues()
        input.send(1, ordered: true, process: values.process) { _ in values.finished += 1 }
        input.send(2, ordered: true, process: values.process) { _ in values.finished += 10 }
        XCTAssertFalse(input.send(3, ordered: true, process: values.process) { _ in values.finished += 100 })
        input.send(4, process: values.process)
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [1, 2, 4])
        XCTAssertEqual(values.finished, 10)
    }

    package func testOrderedCapacityRejectsOverflowWithoutLosingAcceptedClicks() async {
        let input = InputQueue<Int>()
        let values = InputValues()
        for value in 1...16 { XCTAssertTrue(input.send(value, ordered: true, process: values.process)) }
        XCTAssertFalse(input.send(17, ordered: true, process: values.process))
        input.send(99, process: values.process)
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, Array(1...16) + [99])
        XCTAssertEqual(values.ordered, Array(repeating: true, count: 16) + [false])
    }

    package func testClickReplacesEarlierQueuedMotionAndKeepsLaterMotion() async {
        let input = InputQueue<Int>()
        let values = InputValues()
        input.send(1, process: values.process)
        input.send(2, ordered: true, process: values.process)
        input.send(3, process: values.process)
        input.send(4, ordered: true, process: values.process)
        input.send(5, process: values.process)
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [2, 4, 5])
    }

    package func testCancelDropsQueuedInputsAndSuppressesCompletion() async {
        let began = expectation(description: "Old input started")
        let gate = InputGate(began)
        let input = InputQueue<Int>()
        let values = InputValues()
        input.send(1) { value, ordered, ticket in
            await gate.wait()
            if input.accepts(ticket) { await values.process(value, ordered, ticket) }
        } finished: { _ in
            values.finished += 1
        }
        let pending = Task { await input.waitUntilIdle() }
        await fulfillment(of: [began], timeout: 2)
        input.send(2, ordered: true, process: values.process)
        input.send(3, process: values.process)
        input.cancel()
        await gate.release()
        await pending.value
        XCTAssertTrue(values.values.isEmpty)
        XCTAssertEqual(values.finished, 0)
        XCTAssertFalse(input.running)
    }

    package func testOldCompletionCannotClearRestartedInput() async {
        let oldBegan = expectation(description: "Old input started")
        let oldEnded = expectation(description: "Old input ended")
        let newBegan = expectation(description: "New input started")
        let old = InputGate(oldBegan)
        let next = InputGate(newBegan)
        let input = InputQueue<Int>()
        let values = InputValues()
        input.send(1) { value, ordered, ticket in
            await old.wait()
            if input.accepts(ticket) { await values.process(value, ordered, ticket) }
            oldEnded.fulfill()
        } finished: { _ in
            values.finished += 1
        }
        await fulfillment(of: [oldBegan], timeout: 2)
        input.cancel()
        input.send(2) { value, ordered, ticket in
            await next.wait()
            if input.accepts(ticket) { await values.process(value, ordered, ticket) }
        } finished: { _ in
            values.finished += 1
        }
        await fulfillment(of: [newBegan], timeout: 2)
        await old.release()
        await fulfillment(of: [oldEnded], timeout: 2)
        input.send(3, process: values.process)
        XCTAssertTrue(input.running)
        await next.release()
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [2, 3])
        XCTAssertEqual(values.finished, 1)
    }

    package func testCompletionCanStartAnotherBatchAndWaitDrainsBoth() async {
        let input = InputQueue<Int>()
        let values = InputValues()
        input.send(1, process: values.process) { _ in
            values.finished += 1
            input.send(2, process: values.process) { _ in values.finished += 1 }
        }
        await input.waitUntilIdle()
        XCTAssertEqual(values.values, [1, 2])
        XCTAssertEqual(values.finished, 2)
        XCTAssertFalse(input.running)
    }

    package func testIdleQueueReleasesItsTaskAndHandler() async {
        var input: InputQueue<Int>? = InputQueue()
        weak let queue = input
        var values: InputValues? = InputValues()
        weak let received = values
        input?.send(1, process: values!.process)
        await input?.waitUntilIdle()
        values = nil
        input = nil
        XCTAssertNil(queue)
        XCTAssertNil(received)
    }
}

@MainActor private final class InputValues {
    var values: [Int] = []
    var ordered: [Bool] = []
    var finished = 0

    func process(_ value: Int, _ ordered: Bool, _ ticket: InputQueue<Int>.Ticket) async {
        values.append(value)
        self.ordered.append(ordered)
    }
}

private actor InputGate {
    package let began: XCTestExpectation
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    package init(_ began: XCTestExpectation) { self.began = began }

    package func wait() async {
        guard !released else { return }
        began.fulfill()
        await withCheckedContinuation { waiter = $0 }
    }

    package func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
