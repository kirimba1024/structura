import Concurrency
import Diagnostics
import Maps
import MapsCore
import Meshing
import Streaming
import Synchronization
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class DiagnosticsTests: XCTestCase {
    @MainActor func testNormalFlightMonitoringIsBoundedAndDoesNotAddIssueBadges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-flight-heartbeat-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = IssueLog(directory: directory, mode: .normal)
        for revision in 0..<100 { log.observeWorkspace(screen: revision.isMultiple(of: 2) ? "World" : "Isolate", revision: UInt64(revision)) }
        XCTAssertEqual(log.heartbeat?.statistics.active, 1)
        log.recordHeartbeat(MainThreadStall(milliseconds: 1200, activity: MainThreadActivity(command: "Viewport", screen: "Isolate", revision: 99)))
        XCTAssertTrue(log.issues.isEmpty)
        log.stopObservingWorkspace()
        XCTAssertEqual(log.heartbeat?.statistics.active, 0)
        await log.journal?.waitUntilIdle()
        let text = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8)
        XCTAssertTrue(text.contains("main_thread_stall"))
        XCTAssertTrue(text.contains("Isolate"))
    }
    @MainActor func testCommandHeartbeatIsLimitedToProfileModeAndStopsAfterTheAction() {
        for mode in [DiagnosticMode.off, .normal] {
            let log = IssueLog(directory: nil, mode: mode)
            XCTAssertNil(log.beginActivity(command: "Open", screen: "Open", revision: nil))
            XCTAssertNil(log.heartbeat)
        }
        let log = IssueLog(directory: nil, mode: .profile)
        let activity = log.beginActivity(command: "Fill", screen: "World", revision: 42)
        XCTAssertNotNil(activity)
        XCTAssertEqual(log.heartbeat?.statistics.active, 1)
        log.endActivity(activity)
        XCTAssertEqual(log.heartbeat?.statistics.active, 0)
    }

    @MainActor func testHeartbeatJournalsShortStallsButOnlyLongStallsReachIssues() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-heartbeat-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = IssueLog(directory: directory, mode: .profile)
        let context = MainThreadActivity(command: "Fill", screen: "World", revision: 42)
        log.recordHeartbeat(MainThreadStall(milliseconds: 99, activity: context))
        log.recordHeartbeat(MainThreadStall(milliseconds: 250, activity: context))
        XCTAssertTrue(log.issues.isEmpty)
        log.recordHeartbeat(MainThreadStall(milliseconds: 1000, activity: context))
        XCTAssertEqual(log.issues.count, 1)
        await log.journal?.waitUntilIdle()
        let events = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8).split(separator: "\n")
            .map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
        let stalls = events.filter { $0["kind"] == "main_thread_stall" }
        XCTAssertEqual(stalls.count, 2)
        XCTAssertTrue(stalls.allSatisfy { $0["command"] == "Fill" && $0["screen"] == "World" && $0["revision"] == "42" })
        XCTAssertTrue(events.contains { $0["code"] == "main_thread.stall" })
    }
    func testFullCategoryReportFitsTheSnapshotAndIsWritten() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scheduler = WorkScheduler()
        for index in 0..<64 { _ = scheduler.register(name: "\(index)" + String(repeating: "N", count: 128), limit: 1, priority: .foreground) }
        var runtime = RuntimeMetrics()
        let context = FrameContext(
            lighting: "World", savedLight: true, weather: "Thunder", clouds: true, width: 2960, height: 1622, scene: "World", presentation: "Foreground",
            targetFPS: 60)
        for index in 0..<32 {
            let time = 123456.123456789 + Double(index)
            var frame = RuntimeFrame(at: time, context: context)
            frame[.terrain] = index == 0 ? 2000 : 40
            frame.requestInterval = 80
            frame.timing = FrameTiming(
                callbackAt: time - 0.01, requestedAt: time - 0.005, encodingStartedAt: time, submissionDeadline: time + 0.01, targetPresentationAt: time + 0.02)
            let id = try XCTUnwrap(runtime.record(frame))
            runtime.committed(frameID: id, startedAt: time + 0.001, finishedAt: time + 0.002)
            runtime.completed(frameID: id, gpuStartedAt: time + 0.003, gpuFinishedAt: time + 0.004, callbackAt: time + 0.005, recordedAt: time + 0.006)
            runtime.presented(at: time + 0.02, context: context, frameID: id)
        }
        var renderer = RendererReport(
            metrics: FrameMetrics(openedAt: 123456), documentRevision: 42, pendingReplacements: 0, objectAtlasBytes: 0, objectQuads: 0,
            modelBytes: 0, geometryBytes: 0, residentColumns: 0, physicalMemory: 0, workingSet: 0, viewport: [2960, 1622], inFlight: 0, capturePending: false,
            device: "Fixture", error: nil)
        renderer.hitches = runtime.recentHitches(at: 123488)
        renderer.runtime = runtime.profiles(at: 123488)
        XCTAssertEqual(renderer.hitches.count, 32)
        var report = SessionReport(source: nil, camera: .zero, renderer: try renderer.encode(), terrain: nil, document: nil, opening: nil, saving: nil)
        let small = try XCTUnwrap(JSONSerialization.jsonObject(with: report.encode()) as? [String: Any])
        let complete = try XCTUnwrap(small["rendering"] as? [String: Any])
        XCTAssertNil(complete["presented_fps"])
        XCTAssertNotNil(complete["session_presented_fps"])
        XCTAssertNotNil(complete["session_frame_scope"])
        XCTAssertEqual((complete["recent_hitches"] as? [Any])?.count, 32)
        XCTAssertNil(complete["recent_hitches_omitted"])
        report.execution = scheduler.report()
        let clock = Mutex(UInt64(0))
        let reply = Mutex<(@Sendable () -> Void)?>(nil)
        let heartbeat = MainThreadHeartbeat(automaticSampling: false, now: { clock.withLock { $0 } }, deliver: { action in reply.withLock { $0 = action } })
        let activity = heartbeat.begin(
            MainThreadActivity(command: String(repeating: "\n", count: 64), screen: String(repeating: "\n", count: 32), revision: UInt64.max))
        for _ in 0..<64 {
            heartbeat.sample()
            clock.withLock { $0 += 1_000_000_000 }
            let action = try XCTUnwrap(reply.withLock { $0 })
            action()
        }
        heartbeat.end(activity)
        report.mainThread = heartbeat.statistics
        let data = try report.encode()
        XCTAssertLessThanOrEqual(data.count, ActionJournal.snapshotLimit)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rendering = try XCTUnwrap(json["rendering"] as? [String: Any])
        let recent = try XCTUnwrap((rendering["recent_frames"] as? [[String: Any]])?.first)
        let cadence = try XCTUnwrap(recent["cadence"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(cadence["requestedPeriodMilliseconds"] as? Double), 1000 / 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(cadence["observedPeriodMilliseconds"] as? Double), 1000, accuracy: 0.001)
        XCTAssertEqual(cadence["intervalsOver100Milliseconds"] as? Int, 4)
        XCTAssertEqual(cadence["presentationsAfterTarget"] as? Int, 0)
        XCTAssertEqual(recent["deadlineMisses"] as? Int, 0)
        let kept = try XCTUnwrap(rendering["recent_hitches"] as? [[String: Any]])
        let omitted = try XCTUnwrap(rendering["recent_hitches_omitted"] as? Int)
        XCTAssertGreaterThan(kept.count, 0)
        XCTAssertGreaterThan(omitted, 0)
        XCTAssertEqual(kept.count + omitted, 32)
        let worst = try XCTUnwrap(kept.first?["frame"] as? [String: Any])
        XCTAssertEqual(worst["id"] as? Int, 0, "The worst hitch must survive the snapshot budget even when it is the oldest")
        XCTAssertNotNil(worst["timing"])
        let journal = ActionJournal(directory: directory)
        journal.writePerformance(data)
        await journal.waitUntilIdle()
        XCTAssertEqual(journal.statistics.dropped, 0)
        XCTAssertEqual(journal.statistics.failures, 0)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("performance.json")), data)
    }

    @MainActor func testAutomaticReportFailureIsVisibleAndCancellationIsNotAnIssue() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let issues = IssueLog(directory: directory)
        let diagnostics = PerformanceDiagnostics(issues: issues)
        diagnostics.record(at: 0) { throw WorldError.invalid("Expected snapshot failure") }
        for _ in 0..<1000 where issues.issues.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(issues.occurrenceCount, 1)
        XCTAssertTrue(issues.details.contains("Expected snapshot failure"))
        await issues.journal?.waitUntilIdle()
        let events = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8)
        XCTAssertTrue(events.contains("diagnostics.snapshot_failed"))
        diagnostics.record(at: 31) { throw CancellationError() }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(issues.occurrenceCount, 1)
    }

    func testReportIncludesMapQueuesCoverageAndTimingsWithoutInventingAnUnpreparedDuration() throws {
        var report = SessionReport(source: nil, camera: .zero, renderer: nil, terrain: nil, document: nil, opening: nil, saving: nil)
        var surface = MapPreparationMetrics()
        surface.requests = 2
        surface.knownPixels = 256
        surface.totalPixels = 512
        var sources = MapSurfaceSourceMetrics()
        sources.pending = 8
        sources.dropped = 3
        sources.lastQueueMilliseconds = 120
        let value = MapDiagnostics(surface: surface, history: MapHistoryMetrics(columns: 10, bytes: 40960, revision: 4, missingColumns: 2, source: sources))
        report.maps = try JSONEncoder().encode(value)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: report.encode()) as? [String: Any])
        let maps = try XCTUnwrap(json["maps"] as? [String: Any])
        let top = try XCTUnwrap(maps["surface"] as? [String: Any])
        XCTAssertEqual(top["knownPixels"] as? Int, 256)
        XCTAssertEqual(top["totalPixels"] as? Int, 512)
        XCTAssertNil(top["lastMilliseconds"])
        let history = try XCTUnwrap(maps["history"] as? [String: Any])
        let queue = try XCTUnwrap(history["source"] as? [String: Any])
        XCTAssertEqual(queue["pending"] as? Int, 8)
        XCTAssertEqual(queue["dropped"] as? Int, 3)
        XCTAssertEqual(queue["lastQueueMilliseconds"] as? Double, 120)
    }
    func testOrdinaryReportPreservesStageTimingsAndDoesNotInventFrameRates() throws {
        let loading = LoadingProgress(name: "Test world", step: LoadingStep(title: "Reading"), at: 10)
        loading.update(LoadingStep(title: "Textures", completed: 4, total: 4), at: 12)
        XCTAssertTrue(loading.finish(.completed, at: 15))
        XCTAssertFalse(loading.finish(.cancelled, at: 30))
        let frames = try JSONSerialization.data(withJSONObject: FrameMetrics(openedAt: 10).report())
        let report = SessionReport(
            source: "/test/world", camera: SIMD3(1, 2, 3), renderer: frames, terrain: nil, document: nil, opening: loading.snapshot, saving: nil)
        let encoded = try report.encode(at: Date(timeIntervalSince1970: 0), uptime: 100)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let opening = try XCTUnwrap(json["opening"] as? [String: Any])
        let rendering = try XCTUnwrap(json["rendering"] as? [String: Any])
        XCTAssertEqual(opening["outcome"] as? String, "Loaded")
        XCTAssertEqual(opening["seconds"] as? Double, 5)
        let stages = try XCTUnwrap(opening["stages"] as? [[String: Any]])
        XCTAssertEqual(stages.compactMap { $0["seconds"] as? Double }, [2, 3])
        XCTAssertEqual(rendering["presented_frames"] as? Int, 0)
        XCTAssertTrue(rendering["presented_fps"] is NSNull)
        XCTAssertEqual(json["scene_radius_blocks"] as? Int, 512)
    }

    func testPerformanceSnapshotReplacesOneFileAndKeepsJournalEntries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-profile-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ActionJournal(directory: directory)
        for revision in 1...3 {
            let data = try JSONSerialization.data(withJSONObject: ["revision": revision])
            journal.writePerformance(data)
            await journal.waitUntilIdle()
        }
        let file = directory.appendingPathComponent("performance.json")
        let snapshot = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Int]
        XCTAssertEqual(snapshot?["revision"], 3)
        let lines = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        for line in lines {
            let event = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String]
            XCTAssertEqual(event?["kind"], "performance")
        }
        journal.writePerformance(Data(repeating: 65, count: (64 << 10) + 1))
        XCTAssertEqual(try Data(contentsOf: file), try JSONSerialization.data(withJSONObject: ["revision": 3]))
    }
}
