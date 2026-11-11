import Synchronization
import XCTest

@testable import Concurrency

package final class WorkSchedulerTests: XCTestCase {
    package func testIndependentClientsShareOneGlobalConcurrencyLimit() async throws {
        let clients = (0..<24).map { WorkPool(name: "Client \($0)", count: 2) }
        let gate = DispatchSemaphore(value: 0)
        let running = Mutex((current: 0, peak: 0, started: 0))
        let began = expectation(description: "Foreground lane filled")
        began.expectedFulfillmentCount = WorkPriority.foreground.limit
        let tasks = clients.map { client in
            Task {
                try await client.run {
                    let current = running.withLock { value in
                        value.current += 1
                        value.started += 1
                        value.peak = max(value.peak, value.current)
                        return value.started
                    }
                    if current <= WorkPriority.foreground.limit { began.fulfill() }
                    gate.wait()
                    running.withLock { $0.current -= 1 }
                }
            }
        }
        await fulfillment(of: [began], timeout: 3)
        for _ in 0..<300 where clients.reduce(0, { $0 + $1.outstanding }) < clients.count { try await Task.sleep(for: .milliseconds(1)) }
        let statistics = WorkScheduler.shared.statistics
        XCTAssertLessThanOrEqual(statistics.running, WorkScheduler.concurrency)
        XCTAssertGreaterThanOrEqual(statistics.waiting, 18)
        for _ in tasks { gate.signal() }
        for task in tasks { try await task.value }
        XCTAssertLessThanOrEqual(running.withLock { $0.peak }, WorkPriority.foreground.limit)
    }

    package func testInteractiveWorkStartsWhileForegroundClientsAreOccupied() async throws {
        let clients = (0..<6).map { WorkPool(name: "Loading \($0)", count: 1) }
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in clients { gate.signal() } }
        let began = expectation(description: "Loading occupied")
        let interactive = expectation(description: "Interactive request completed")
        began.expectedFulfillmentCount = clients.count
        let loading = clients.map { client in
            Task {
                try await client.run {
                    began.fulfill()
                    gate.wait()
                }
            }
        }
        await fulfillment(of: [began], timeout: 3)
        let immediate = WorkPool(name: "Immediate edit", count: 1, priority: .interactive)
        let task = Task { try await immediate.run { interactive.fulfill() } }
        await fulfillment(of: [interactive], timeout: 2)
        try await task.value
        for _ in clients { gate.signal() }
        for task in loading { try await task.value }
    }
}
