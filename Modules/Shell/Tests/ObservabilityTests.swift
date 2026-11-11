import Concurrency
import Diagnostics
import Meshing
import Synchronization
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class ObservabilityTests: XCTestCase {
    func testMetalDiagnosticsDistinguishEnabledAndDisabledFlags() {
        XCTAssertEqual(MetalRuntimeDiagnostics.active(in: [:]), [])
        XCTAssertEqual(MetalRuntimeDiagnostics.active(in: ["MTL_DEBUG_LAYER": "0", "MTL_SHADER_VALIDATION": "false", "MTL_CAPTURE_ENABLED": "NO"]), [])
        XCTAssertEqual(MetalRuntimeDiagnostics.active(in: ["MTL_DEBUG_LAYER": "1", "MTL_SHADER_VALIDATION": "1"]), ["API Validation", "Shader Validation"])
    }

    func testDiagnosticModeIsExplicitAndRejectsUnknownValues() throws {
        XCTAssertEqual(try LaunchOptions([]).diagnostics, .normal)
        for mode in [DiagnosticMode.off, .normal, .profile] {
            XCTAssertEqual(try LaunchOptions(["--diagnostics", mode.rawValue]).diagnostics, mode)
        }
        XCTAssertThrowsError(try LaunchOptions(["--diagnostics", "verbose"]))
    }

    func testHistogramBoundsAndOverflowKeepAllValidMeasurements() {
        var duration = WorkDuration()
        for value in [0, 0.1, 0.11, 8192, 9000, -1, .infinity, .nan] { duration.record(value) }
        XCTAssertEqual(duration.count, 5)
        XCTAssertEqual(duration.buckets.reduce(0, +), 5)
        XCTAssertEqual(duration.buckets[0], 2)
        XCTAssertEqual(duration.buckets[1], 1)
        XCTAssertEqual(duration.buckets.last, 1)
        XCTAssertEqual(duration.maximumMilliseconds, 9000)
    }

    func testSchedulerRecordsTerminalOutcomesAndProfileDurations() async throws {
        let scheduler = WorkScheduler(mode: .profile)
        let pool = WorkPool(name: "Measured operation", count: 1, scheduler: scheduler)
        let answer = try await pool.run { 42 }
        XCTAssertEqual(answer, 42)
        do {
            _ = try await pool.run { throw WorldError.invalid("Expected test failure") }
            XCTFail("Failure lost")
        } catch {}
        do {
            _ = try await pool.run { throw CancellationError() }
            XCTFail("Cancellation lost")
        } catch is CancellationError {} catch { XCTFail("Wrong cancellation") }
        for _ in 0..<1000 where scheduler.statistics.running != 0 { try await Task.sleep(for: .milliseconds(1)) }
        let metrics = try XCTUnwrap(scheduler.report().categories.first)
        XCTAssertEqual(metrics.accepted, 3)
        XCTAssertEqual(metrics.started, 3)
        XCTAssertEqual(metrics.completed, 1)
        XCTAssertEqual(metrics.failed, 1)
        XCTAssertEqual(metrics.cancelled, 1)
        XCTAssertEqual(metrics.queue.count, 3)
        XCTAssertEqual(metrics.execution.count, 3)
        XCTAssertEqual(scheduler.report().profileJobsRemaining, 9997)
    }

    func testQueuedCancellationReleasesCapturedWorkAndCountsItOnce() async throws {
        let scheduler = WorkScheduler(mode: .profile)
        let gate = DispatchSemaphore(value: 0)
        let pool = WorkPool(name: "Cancellation", count: 1, scheduler: scheduler)
        let started = expectation(description: "Worker occupied")
        let first = Task {
            try await pool.run {
                started.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 3)
        let second = Task { try await pool.run { XCTFail("Cancelled queued work ran") } }
        for _ in 0..<1000 where scheduler.statistics.waiting == 0 { try await Task.sleep(for: .milliseconds(1)) }
        second.cancel()
        do {
            try await second.value
            XCTFail("Cancellation lost")
        } catch is CancellationError {} catch { XCTFail("Wrong cancellation") }
        gate.signal()
        try await first.value
        for _ in 0..<1000 where scheduler.statistics.running != 0 { try await Task.sleep(for: .milliseconds(1)) }
        let metrics = try XCTUnwrap(scheduler.report().categories.first)
        XCTAssertEqual(metrics.accepted, 2)
        XCTAssertEqual(metrics.started, 1)
        XCTAssertEqual(metrics.cancelled, 1)
        XCTAssertEqual(metrics.completed, 1)
        XCTAssertEqual(scheduler.statistics.waiting, 0)
    }

    func testOffDoesNotCollectAndCategoryCardinalityIsBounded() async throws {
        let scheduler = WorkScheduler(mode: .off)
        let pool = WorkPool(name: "Disabled", count: 1, scheduler: scheduler)
        _ = try await pool.run { 1 }
        for _ in 0..<1000 where scheduler.statistics.running != 0 { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(scheduler.report().categories.first?.accepted, 0)
        XCTAssertEqual(scheduler.report().categories.first?.execution.count, 0)
        for index in 0..<1000 { scheduler.retire(scheduler.register(name: "Category \(index)", limit: 1, priority: .foreground)) }
        XCTAssertEqual(scheduler.report().categories.count, WorkScheduler.categoryLimit)
        XCTAssertEqual(scheduler.report().categories.last?.name, "Other work")
    }

    func testNormalSamplesIDsAndReportsQueueRejection() async throws {
        let scheduler = WorkScheduler()
        let client = scheduler.register(name: "Sampling", limit: 1, priority: .foreground)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Worker occupied")
        let first = UUID(uuid: (1, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        XCTAssertTrue(
            scheduler.enqueue(
                client: client, id: first, cancelled: { false },
                execute: {
                    started.fulfill()
                    gate.wait()
                    return .completed
                }))
        await fulfillment(of: [started], timeout: 3)
        for index in 0..<1024 {
            let id = UUID(uuid: (UInt8(index % 256), UInt8(index / 256), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
            XCTAssertTrue(scheduler.enqueue(client: client, id: id, cancelled: { false }, execute: { .completed }))
        }
        XCTAssertFalse(scheduler.enqueue(client: client, id: UUID(), cancelled: { false }, execute: { .completed }))
        gate.signal()
        for _ in 0..<3000 where scheduler.outstanding(client) != 0 { try await Task.sleep(for: .milliseconds(1)) }
        let metrics = try XCTUnwrap(scheduler.report().categories.first)
        XCTAssertEqual(metrics.accepted, 1025)
        XCTAssertEqual(metrics.completed, 1025)
        XCTAssertEqual(metrics.rejected, 1)
        XCTAssertEqual(metrics.queue.count, 16)
        XCTAssertEqual(metrics.execution.count, 16)
        XCTAssertEqual(metrics.profileSamples, 0)
        scheduler.retire(client)
    }

    func testRunningCancellationMeasuresWorkerReleaseInsteadOfEarlyContinuation() async throws {
        let scheduler = WorkScheduler()
        let pool = WorkPool(name: "Running cancellation", count: 1, scheduler: scheduler)
        let started = expectation(description: "Worker running")
        let gate = DispatchSemaphore(value: 0)
        let task = Task {
            try await pool.runCancellable { check in
                started.fulfill()
                gate.wait()
                try check()
            }
        }
        await fulfillment(of: [started], timeout: 3)
        task.cancel()
        do {
            try await task.value
            XCTFail("Cancellation lost")
        } catch is CancellationError {} catch { XCTFail("Wrong cancellation") }
        XCTAssertEqual(scheduler.statistics.running, 1)
        XCTAssertEqual(scheduler.report().categories.first?.cancellationRelease.count, 0)
        gate.signal()
        for _ in 0..<1000 where scheduler.statistics.running != 0 { try await Task.sleep(for: .milliseconds(1)) }
        let metrics = try XCTUnwrap(scheduler.report().categories.first)
        XCTAssertEqual(metrics.cancellationRequests, 1)
        XCTAssertEqual(metrics.cancelled, 1)
        XCTAssertEqual(metrics.cancellationRelease.count, 1)
        XCTAssertEqual(metrics.cancelledWhileWaiting, 0)
    }

    func testJournalFloodRemainsBoundedAndKeepsLatestSnapshotAndIssue() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = DispatchSemaphore(value: 0)
        let entered = expectation(description: "Writer occupied")
        let first = Mutex(true)
        let journal = ActionJournal(
            directory: directory, countLimit: 8, byteLimit: 8192,
            beforeWrite: {
                if first.withLock({
                    let value = $0
                    $0 = false
                    return value
                }) {
                    entered.fulfill()
                    gate.wait()
                }
            })
        journal.write(["kind": "action", "label": "first"])
        await fulfillment(of: [entered], timeout: 3)
        for index in 0..<1000 {
            journal.write(["kind": "action", "index": String(index)])
            journal.writePerformance(Data("{\"revision\":\(index)}".utf8))
        }
        journal.write(["kind": "issue", "code": "test.failure"])
        XCTAssertLessThanOrEqual(journal.statistics.queued, 8)
        XCTAssertLessThanOrEqual(journal.statistics.queuedBytes, 8192)
        XCTAssertGreaterThan(journal.statistics.dropped, 0)
        XCTAssertGreaterThan(journal.statistics.coalesced, 0)
        gate.signal()
        await journal.waitUntilIdle()
        XCTAssertEqual(journal.statistics.queued, 0)
        XCTAssertEqual(journal.statistics.queuedBytes, 0)
        let snapshot = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("performance.json"))) as? [String: Int]
        XCTAssertEqual(snapshot?["revision"], 999)
        let lines = try String(contentsOf: journal.file, encoding: .utf8)
        XCTAssertTrue(lines.contains("test.failure"))
    }

    func testJournalWriteFailureIsVisibleWithoutRecursion() async {
        let journal = ActionJournal(directory: URL(fileURLWithPath: "/unused"), beforeWrite: { throw WorldError.invalid("Expected disk failure") })
        for _ in 0..<10 { journal.write(["kind": "issue"]) }
        await journal.waitUntilIdle()
        XCTAssertEqual(journal.statistics.failures, 10)
        XCTAssertEqual(journal.statistics.written, 0)
        XCTAssertEqual(journal.statistics.lastError, "Expected disk failure")
        XCTAssertEqual(journal.statistics.queuedBytes, 0)
    }

    @MainActor func testRepeatedIssueDetailsAreRateLimitedButEveryOccurrenceIsCounted() {
        let log = IssueLog(directory: nil)
        for _ in 0..<100 { log.report("Same failure", code: "test.failure") }
        XCTAssertEqual(log.occurrenceCount, 100)
        XCTAssertEqual(log.issues.count, 1)
        let off = IssueLog(directory: nil, mode: .off)
        off.report("Visible failure")
        off.action(
            "Disabled", status: "Done", started: 0,
            details: {
                XCTFail("Disabled diagnostics prepared metadata")
                return [:]
            }())
        XCTAssertEqual(off.issues.count, 1)
        XCTAssertEqual(off.occurrenceCount, 0)
    }

    func testInputRepeatAndReorderedCallbacksDoNotInflateLatencySampleCount() throws {
        var frames = FrameMetrics(openedAt: 1)
        frames.presented(at: 1.2, terrain: true, inputAt: 1.1)
        frames.presented(at: 1.3, terrain: true, inputAt: 1.1)
        frames.presented(at: 1.15, terrain: true, inputAt: 1.1)
        frames.presented(at: 1.4, terrain: true, inputAt: 1.35)
        frames.presented(at: 1.5, terrain: true, inputAt: 1.1)
        XCTAssertEqual(frames.input.count, 2)
        XCTAssertEqual(frames.reorderedInputs, 1)
        XCTAssertEqual(try XCTUnwrap(frames.report()["input_to_present_p95_ms"] as? Double), 50, accuracy: 0.001)
        XCTAssertTrue(frames.report()["frame_interval_p99_ms"] is NSNull)
        var off = FrameMetrics(openedAt: 1, mode: .off)
        off.presented(at: 2, terrain: true, inputAt: 1)
        XCTAssertEqual(off.frames, 0)
        XCTAssertEqual(off.input.count, 0)
    }
}
