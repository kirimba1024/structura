import Foundation
import Synchronization
import XCTest

@testable import Concurrency

final class WorkFailureTests: XCTestCase {
    func testFailuresKeepDomainCodeAndLatestReasonWithoutCountingCancellation() async throws {
        let scheduler = WorkScheduler()
        let pool = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        for message in ["First region", "Second region"] {
            do {
                try await pool.run { throw NSError(domain: "Region", code: 7, userInfo: [NSLocalizedDescriptionKey: message]) }
                XCTFail("The read succeeded")
            } catch let error as NSError {
                XCTAssertEqual(error.domain, "Region")
                XCTAssertEqual(error.code, 7)
            }
        }
        do { try await pool.run { throw CancellationError() } } catch { XCTAssertTrue(error is CancellationError) }
        let report = try await pool.run { scheduler.report() }
        let metrics = try XCTUnwrap(report.categories.first)
        XCTAssertEqual(metrics.failed, 2)
        XCTAssertEqual(metrics.cancelled, 1)
        let reasons = try XCTUnwrap(metrics.failureReasons)
        XCTAssertEqual(reasons.count, 1)
        XCTAssertEqual(reasons[0].domain, "Region")
        XCTAssertEqual(reasons[0].code, 7)
        XCTAssertEqual(reasons[0].count, 2)
        XCTAssertEqual(reasons[0].message, "Second region")
        XCTAssertFalse(reasons[0].messageIsTruncated)
        XCTAssertNil(metrics.otherFailures)
    }

    func testReasonAndUnicodeLimitsKeepEveryFailureInTheTotals() async throws {
        let scheduler = WorkScheduler()
        let pool = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        let message = "e" + String(repeating: "\u{301}", count: 10_000)
        for code in 0..<12 {
            do { try await pool.run { throw NSError(domain: "Region", code: code, userInfo: [NSLocalizedDescriptionKey: message]) } } catch {}
        }
        do { try await pool.run { throw NSError(domain: String(repeating: "x", count: 129), code: 0) } } catch {}
        let report = try await pool.run { scheduler.report() }
        let metrics = try XCTUnwrap(report.categories.first)
        XCTAssertEqual(metrics.failed, 13)
        let reasons = try XCTUnwrap(metrics.failureReasons)
        XCTAssertEqual(reasons.count, 8)
        XCTAssertEqual(metrics.otherFailures, 5)
        XCTAssertEqual(reasons.reduce(0) { $0 + $1.count } + (metrics.otherFailures ?? 0), metrics.failed)
        XCTAssertTrue(reasons.allSatisfy { $0.message.unicodeScalars.count == 256 && $0.message.utf8.count <= 1024 && $0.messageIsTruncated })
        XCTAssertEqual(report.failureReasonLimit, 8)
        XCTAssertEqual(report.failureMessageScalarLimit, 256)
        XCTAssertEqual(report.failureDomainScalarLimit, 128)
    }

    func testOffDoesNotEvaluateOrRetainErrorDescriptions() async throws {
        let scheduler = WorkScheduler(mode: .off)
        let pool = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        let descriptions = Mutex(0)
        do {
            try await pool.run {
                throw ObservedFailure {
                    _ = scheduler.report()
                    descriptions.withLock { $0 += 1 }
                    return "Fixture failure"
                }
            }
        } catch {}
        let report = try await pool.run { scheduler.report() }
        XCTAssertEqual(descriptions.withLock { $0 }, 0)
        XCTAssertEqual(report.categories.first?.failed, 0)
        XCTAssertNil(report.categories.first?.failureReasons)
        XCTAssertNil(report.categories.first?.otherFailures)
    }

    func testErrorDescriptionCanReadTheSchedulerWithoutHoldingItsLock() async throws {
        let scheduler = WorkScheduler()
        let pool = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        let descriptions = Mutex(0)
        do {
            try await pool.run {
                throw ObservedFailure {
                    _ = scheduler.report()
                    descriptions.withLock { $0 += 1 }
                    return "Fixture failure"
                }
            }
        } catch {}
        let report = try await pool.run { scheduler.report() }
        XCTAssertEqual(descriptions.withLock { $0 }, 1)
        XCTAssertEqual(report.categories.first?.failureReasons?.first?.message, "Fixture failure")
    }

    func testReportsEncodeReasonsAndDecodeOlderReportsWithoutInventingThem() async throws {
        let scheduler = WorkScheduler()
        let pool = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        do { try await pool.run { throw NSError(domain: "Region", code: 3, userInfo: [NSLocalizedDescriptionKey: "Read failed"]) } } catch {}
        let report = try await pool.run { scheduler.report() }
        let encoded = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(WorkReport.self, from: encoded)
        XCTAssertEqual(decoded.categories.first?.failureReasons?.first?.message, "Read failed")
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["failureReasonLimit", "failureMessageScalarLimit", "failureDomainScalarLimit"] { old.removeValue(forKey: key) }
        var categories = try XCTUnwrap(old["categories"] as? [[String: Any]])
        for index in categories.indices {
            categories[index].removeValue(forKey: "failureReasons")
            categories[index].removeValue(forKey: "otherFailures")
        }
        old["categories"] = categories
        let legacy = try JSONDecoder().decode(WorkReport.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(legacy.categories.first?.failed, 1)
        XCTAssertNil(legacy.categories.first?.failureReasons)
        XCTAssertNil(legacy.failureReasonLimit)
    }
}

private struct ObservedFailure: LocalizedError, Sendable {
    let describe: @Sendable () -> String
    var errorDescription: String? { describe() }
}
