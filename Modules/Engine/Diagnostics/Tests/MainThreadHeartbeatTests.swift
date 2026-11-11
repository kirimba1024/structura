import Foundation
import Synchronization
import XCTest

@testable import Diagnostics

final class MainThreadHeartbeatTests: XCTestCase {
    func testManyShortActionsCannotAccumulateQueuedMainThreadReplies() {
        let replies = Mutex([@Sendable () -> Void]())
        let monitor = MainThreadHeartbeat(automaticSampling: false, deliver: { reply in replies.withLock { $0.append(reply) } })
        for _ in 0..<1000 {
            let scope = monitor.begin(MainThreadActivity(command: "Inspect", screen: "Data"))
            monitor.end(scope)
        }
        XCTAssertEqual(replies.withLock { $0.count }, 1)
    }
    func testOnlyOneReplyCanQueueAndEndingAnActionCapturesItsFinalDelay() throws {
        let clock = Mutex(UInt64(0))
        let replies = Mutex([@Sendable () -> Void]())
        let events = Mutex([MainThreadStall]())
        let monitor = MainThreadHeartbeat(
            automaticSampling: false, now: { clock.withLock { $0 } }, deliver: { reply in replies.withLock { $0.append(reply) } },
            record: { event in events.withLock { $0.append(event) } })
        let context = MainThreadActivity(command: "Fill", screen: "World", revision: 42)
        let scope = monitor.begin(context)
        for _ in 0..<1000 { monitor.sample() }
        XCTAssertEqual(replies.withLock { $0.count }, 1)
        clock.withLock { $0 = 250_000_000 }
        monitor.end(scope)
        XCTAssertEqual(monitor.statistics.active, 0)
        XCTAssertEqual(monitor.statistics.over250, 1)
        XCTAssertEqual(events.withLock { $0.first?.activity }, context)
        let reply = try XCTUnwrap(replies.withLock { $0.first })
        reply()
        XCTAssertEqual(monitor.statistics.samples, 1)
        monitor.sample()
        XCTAssertEqual(replies.withLock { $0.count }, 1)
    }

    func testThresholdsAndBoundedHistoryPreserveAggregateCounts() throws {
        let clock = Mutex(UInt64(0))
        let reply = Mutex<(@Sendable () -> Void)?>(nil)
        let monitor = MainThreadHeartbeat(automaticSampling: false, now: { clock.withLock { $0 } }, deliver: { action in reply.withLock { $0 = action } })
        let scope = monitor.begin(MainThreadActivity(command: "Save", screen: "World", revision: 7))
        for duration in [99, 100, 249, 250, 999, 1000] + Array(repeating: 1000, count: 40) {
            monitor.sample()
            clock.withLock { $0 += UInt64(duration) * 1_000_000 }
            let action = try XCTUnwrap(reply.withLock { $0 })
            action()
        }
        let value = monitor.statistics
        XCTAssertEqual(value.samples, 46)
        XCTAssertEqual(value.over100, 45)
        XCTAssertEqual(value.over250, 43)
        XCTAssertEqual(value.over1000, 41)
        XCTAssertEqual(value.maximumMilliseconds, 1000)
        XCTAssertEqual(value.recent.count, MainThreadHeartbeat.eventCapacity)
        XCTAssertTrue(value.recent.allSatisfy(\.isIssue))
        XCTAssertNil(value.p99Milliseconds)
        monitor.end(scope)
    }

    func testCompletedAndOldRepliesCannotReplaceANewAction() throws {
        let clock = Mutex(UInt64(0))
        let replies = Mutex([@Sendable () -> Void]())
        let monitor = MainThreadHeartbeat(
            automaticSampling: false, now: { clock.withLock { $0 } }, deliver: { action in replies.withLock { $0.append(action) } })
        let first = monitor.begin(MainThreadActivity(command: "Open", screen: "World", revision: nil))
        clock.withLock { $0 = 100_000_000 }
        monitor.end(first)
        let second = monitor.begin(MainThreadActivity(command: "Inspect", screen: "Data", revision: 9))
        let old = try XCTUnwrap(replies.withLock { $0.first })
        old()
        clock.withLock { $0 = 400_000_000 }
        let latest = try XCTUnwrap(replies.withLock { $0.last })
        latest()
        XCTAssertEqual(monitor.statistics.samples, 2)
        XCTAssertEqual(monitor.statistics.recent.last?.activity.command, "Inspect")
        XCTAssertEqual(monitor.statistics.recent.last?.milliseconds, 300)
        monitor.end(second)
    }

    func testActivityBudgetAndMissingRevisionRemainExplicit() throws {
        let monitor = MainThreadHeartbeat(automaticSampling: false, deliver: { _ in })
        let context = MainThreadActivity(command: "Open", screen: "World")
        let scopes = (0..<64).compactMap { _ in monitor.begin(context) }
        XCTAssertEqual(scopes.count, 64)
        XCTAssertNil(monitor.begin(context))
        XCTAssertEqual(monitor.statistics.droppedActivities, 1)
        for scope in scopes { monitor.end(scope) }
        XCTAssertEqual(monitor.statistics.active, 0)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(monitor.statistics)) as? [String: Any]
        XCTAssertEqual(encoded?["active"] as? Int, 0)
        XCTAssertNil(context.revision)
    }
}
