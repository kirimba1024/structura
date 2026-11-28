import Concurrency
import CryptoKit
import Diagnostics
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DiagnosticsLoadMeasurementsTests: XCTestCase {
    private static let framesPerSecond = 60
    private static let seconds = 60
    private static let queueBudget = 1000.0 / Double(framesPerSecond)
    private static let reportBudget = 50.0
    private static let cameraYaw = 45.0

    private enum Load: String {
        case off, normal, periodic, reports
        var mode: DiagnosticMode { self == .off ? .off : .normal }
        var reportCount: Int {
            switch self {
            case .off, .normal: 0
            case .periodic: 2
            case .reports: 20
            }
        }
    }

    private struct ReportSample: Encodable, Sendable {
        let requestedAt: Double
        let collectedAt: Double
        let persistedAt: Double?
        let bytes: Int
        var elapsed: Double { ((persistedAt ?? collectedAt) - requestedAt) * 1000 }
    }

    private struct RouteSample: Sendable {
        let frames: [FullRouteFrameRecord]
        let reports: [ReportSample]
        let startedAt: Double
        let finishedAt: Double
        let cpuMilliseconds: Double
    }

    private struct TimingSummary: Encodable {
        let samples: Int
        let p50: Double?
        let p95: Double?
        let p99: Double?
        let maximum: Double?
        let over50: Int
        let over100: Int

        init(_ values: [Double]) {
            let ordered = values.sorted()
            func percentile(_ fraction: Double) -> Double? {
                ordered.isEmpty ? nil : ordered[Int(Double(ordered.count - 1) * fraction)]
            }
            samples = ordered.count
            p50 = percentile(0.5)
            p95 = percentile(0.95)
            p99 = percentile(0.99)
            maximum = ordered.last
            over50 = ordered.count { $0 > 50 }
            over100 = ordered.count { $0 > 100 }
        }
    }

    func testMeasureOff() async throws { try await measure(.off) }
    func testMeasureNormal() async throws { try await measure(.normal) }
    func testMeasurePeriodicSnapshots() async throws { try await measure(.periodic) }
    func testMeasureTwentyReports() async throws { try await measure(.reports) }

    private func measure(_ load: Load) async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        let directory = URL(fileURLWithPath: try XCTUnwrap(environment["STRUCTURA_PERFORMANCE_OUTPUT"]))
        let fixture = try MixedLoadWorld()
        defer { fixture.remove() }
        let log = IssueLog(directory: fixture.root.appendingPathComponent("logs"), mode: load.mode)
        let scheduler = WorkScheduler.shared
        let previous = scheduler.report().mode
        scheduler.configure(load.mode, profile: DiagnosticLogging.profile)
        defer { scheduler.configure(previous, profile: DiagnosticLogging.profile) }
        let graphics = try await FullRouteMeasurementDriver(
            world: fixture.world, materials: TestResources.materials(), output: fixture.root, width: 640, height: 360, issues: log)
        do {
            let report = try await measure(load, graphics: graphics, fixture: fixture, environment: environment)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try report.write(to: directory.appendingPathComponent(load.rawValue + ".json"), options: .atomic)
        } catch {
            await graphics.close()
            throw error
        }
        await graphics.close()
    }

    private func measure(
        _ load: Load, graphics: FullRouteMeasurementDriver, fixture: MixedLoadWorld, environment: [String: String]
    ) async throws -> Data {
        let session = graphics.session
        let coordinator = try XCTUnwrap(session.coordinator)
        session.camera.position = SIMD3(8.5, 26, 8.5)
        session.camera.yaw = Self.cameraYaw
        session.camera.pitch = 34
        session.viewOptions.animatedTextures = false
        session.viewOptions.clouds = false
        session.viewOptions.weatherMode = .clear
        try await graphics.waitForInitialTerrain()
        await session.maps.waitUntilIdle()
        for _ in 0..<12 { try await graphics.draw(action: nil, record: false, tickSession: false) }
        let control = pixelDigest(graphics)
        let journal = session.issues.journal
        if let journal, session.loading?.snapshot.outcome == .completed {
            let snapshot = journal.file.deletingLastPathComponent().appendingPathComponent("performance.json")
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !FileManager.default.fileExists(atPath: snapshot.path) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.path))
        }
        await journal?.waitUntilIdle()
        let openingReports = try snapshotCount(journal)
        session.issues.observeWorkspace(screen: "World", revision: graphics.editing.documentRevision)
        defer { session.issues.stopObservingWorkspace() }
        let terrainBefore = await coordinator.statistics()
        let journalBefore = journal?.statistics
        let thermalBefore = ProcessInfo.processInfo.thermalState.rawValue
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(100)) { @MainActor in
            try await self.run(load, graphics: graphics)
        }
        let route = try outcome.get()
        let thermalAfter = ProcessInfo.processInfo.thermalState.rawValue
        let snapshots = try snapshotCount(journal) - openingReports
        let journalAfter = journal?.statistics
        let terrainAfter = await coordinator.statistics()
        let ring = await graphics.renderer.recordedFrames(since: route.startedAt)
        session.camera.yaw = Self.cameraYaw
        try await graphics.draw(action: nil, record: false, tickSession: false)
        XCTAssertEqual(pixelDigest(graphics), control)
        XCTAssertFalse(graphics.hasWindow)
        XCTAssertGreaterThan(terrainBefore.loaded, 0)
        XCTAssertEqual(terrainBefore.loaded, terrainAfter.loaded)
        XCTAssertEqual(terrainBefore.products.meshBuilds, terrainAfter.products.meshBuilds)
        XCTAssertEqual(try Data(contentsOf: fixture.region), fixture.originalRegion)
        XCTAssertEqual(route.frames.count, Self.framesPerSecond * Self.seconds)
        XCTAssertTrue(route.frames.allSatisfy { $0.view == "scene" && $0.rendererQueueMilliseconds != nil && $0.gpuMilliseconds != nil })
        XCTAssertEqual(route.reports.count, load.reportCount)
        XCTAssertEqual(snapshots, load.reportCount)
        XCTAssertTrue(route.reports.allSatisfy { $0.bytes > 0 && $0.bytes <= ActionJournal.snapshotLimit })
        XCTAssertEqual(ring.count, load == .off ? 0 : RuntimeMetrics.capacity)
        if let before = journalBefore, let after = journalAfter {
            XCTAssertEqual(after.failures, before.failures)
            XCTAssertEqual(after.dropped, before.dropped)
            XCTAssertEqual(after.coalesced, before.coalesced)
            XCTAssertEqual(after.queued, 0)
            XCTAssertLessThanOrEqual(after.peakQueued, 256)
            XCTAssertLessThanOrEqual(after.peakQueuedBytes, 256 << 10)
        }
        let overlapping = route.frames.filter { frame in
            route.reports.contains { request in
                frame.requestedAt <= (request.persistedAt ?? request.collectedAt) && frame.completedAt >= request.requestedAt
            }
        }
        let overlappingRequests = route.reports.count { request in
            route.frames.contains { $0.requestedAt <= (request.persistedAt ?? request.collectedAt) && $0.completedAt >= request.requestedAt }
        }
        XCTAssertEqual(overlappingRequests, load.reportCount)

        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
        let queue = TimingSummary(route.frames.compactMap(\.rendererQueueMilliseconds))
        let affectedQueue = TimingSummary(overlapping.compactMap(\.rendererQueueMilliseconds))
        let reports = TimingSummary(route.reports.map(\.elapsed))
        let result: [String: Any] = [
            "status": "complete", "scenario": load.rawValue, "process_id": ProcessInfo.processInfo.processIdentifier,
            "source_sha256": try XCTUnwrap(environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"]),
            "duration_seconds": route.finishedAt - route.startedAt, "process_cpu_ms": route.cpuMilliseconds, "memory": memory.fields,
            "thermal_before": thermalBefore, "thermal_after": thermalAfter, "frame_count": route.frames.count,
            "frame_completion_ms": try object(TimingSummary(route.frames.map { ($0.completedAt - $0.requestedAt) * 1000 })),
            "frame_completion_gap_ms": try object(TimingSummary(zip(route.frames.dropFirst(), route.frames).map { ($0.completedAt - $1.completedAt) * 1000 })),
            "renderer_queue_ms": try object(queue), "renderer_queue_overlapping_reports_ms": try object(affectedQueue),
            "gpu_ms": try object(TimingSummary(route.frames.compactMap(\.gpuMilliseconds))), "runtime_ring_count": ring.count,
            "reports": try object(route.reports), "reports_ms": try object(reports), "overlapping_render_requests": overlappingRequests,
            "written_snapshots": snapshots, "journal_before": try journalBefore.map { try object($0) } ?? NSNull(),
            "journal_after": try journalAfter.map { try object($0) } ?? NSNull(),
            "journal_write_ms": (journalAfter?.writeMilliseconds ?? 0) - (journalBefore?.writeMilliseconds ?? 0),
            "ready_columns": terrainAfter.loaded, "control_pixel_sha256": control,
            "budgets": ["renderer_queue_p99_ms": Self.queueBudget, "renderer_queue_during_report_max_ms": Self.queueBudget, "report_ms": Self.reportBudget],
            "observed_within_absolute_budgets": (queue.p99 ?? .infinity) <= Self.queueBudget
                && (affectedQueue.maximum ?? 0) <= Self.queueBudget && (reports.maximum ?? 0) <= Self.reportBudget,
        ]
        return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    }

    private func run(_ load: Load, graphics: FullRouteMeasurementDriver) async throws -> RouteSample {
        let session = graphics.session
        let periodic = PerformanceDiagnostics(issues: session.issues)
        defer { periodic.cancel() }
        var automatic: [ReportSample] = []
        var manual: [Task<ReportSample, Error>] = []
        defer { for request in manual { request.cancel() } }
        let clock = ContinuousClock()
        let start = clock.now
        let beganAt = ProcessInfo.processInfo.systemUptime
        let cpu = ScenarioBenchmark.cpuTime()
        var frames: [FullRouteFrameRecord] = []
        frames.reserveCapacity(Self.framesPerSecond * Self.seconds)
        for index in 0..<(Self.framesPerSecond * Self.seconds) {
            try await clock.sleep(until: start.advanced(by: .nanoseconds(Int64(index) * 1_000_000_000 / Int64(Self.framesPerSecond))))
            let now = ProcessInfo.processInfo.systemUptime
            session.camera.yaw = Self.cameraYaw + 24 * sin(Double(index) * .pi / 600)
            switch load {
            case .periodic:
                periodic.record(at: now) {
                    let report = try await session.performanceReport()
                    automatic.append(ReportSample(requestedAt: now, collectedAt: ProcessInfo.processInfo.systemUptime, persistedAt: nil, bytes: report.count))
                    return report
                }
            case .reports where index % 180 == 90:
                manual.append(
                    Task {
                        let report = try await session.performanceReport()
                        let collected = ProcessInfo.processInfo.systemUptime
                        session.issues.performance(report)
                        await session.issues.journal?.waitUntilIdle()
                        return ReportSample(requestedAt: now, collectedAt: collected, persistedAt: ProcessInfo.processInfo.systemUptime, bytes: report.count)
                    })
            default:
                break
            }
            frames.append(try await graphics.draw(action: nil, record: false, tickSession: false))
        }
        try await clock.sleep(until: start.advanced(by: .seconds(Self.seconds)))
        var reports: [ReportSample] = []
        for request in manual { reports.append(try await request.value) }
        await session.issues.journal?.waitUntilIdle()
        return RouteSample(
            frames: frames, reports: automatic + reports, startedAt: beganAt, finishedAt: ProcessInfo.processInfo.systemUptime,
            cpuMilliseconds: ScenarioBenchmark.cpuTime() - cpu)
    }

    private func snapshotCount(_ journal: ActionJournal?) throws -> Int {
        guard let journal else { return 0 }
        let previous = journal.file.deletingLastPathComponent().appendingPathComponent("actions.1.jsonl")
        return try [journal.file, previous].filter { FileManager.default.fileExists(atPath: $0.path) }.reduce(0) { count, file in
            let data = try Data(contentsOf: file)
            return count
                + (try data.split(separator: 10).count { line in
                    let record = try JSONSerialization.jsonObject(with: Data(line)) as? [String: String]
                    return record?["kind"] == "performance"
                })
        }
    }

    private func pixelDigest(_ graphics: FullRouteMeasurementDriver) -> String {
        SHA256.hash(data: Data(SceneCapture.pixels(graphics.texture))).map { String(format: "%02x", $0) }.joined()
    }
}
