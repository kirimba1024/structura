import Maps
import Voxel
import Meshing
import MapsCore
import WorldModel
import Concurrency
import Diagnostics
import WorldFiles
import Streaming
@testable import Concurrency
@testable import WorldModel
import XCTest
@testable import Shell

final class DiagnosticsTests: XCTestCase {
    func testFullCategoryReportFitsTheSnapshotAndIsWritten() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scheduler = WorkScheduler()
        for index in 0..<64 { _ = scheduler.register(name: "\(index)"+String(repeating: "N",count: 128),limit: 1,priority: .foreground) }
        var report = SessionReport(source: nil,camera: .zero,renderer: nil,terrain: nil,document: nil,opening: nil,saving: nil)
        report.execution = scheduler.report()
        let data = try report.encode()
        XCTAssertLessThanOrEqual(data.count,ActionJournal.snapshotLimit)
        let journal = ActionJournal(directory: directory)
        journal.writePerformance(data); await journal.waitUntilIdle()
        XCTAssertEqual(journal.statistics.dropped,0); XCTAssertEqual(journal.statistics.failures,0)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("performance.json")),data)
    }

    @MainActor func testAutomaticReportFailureIsVisibleAndCancellationIsNotAnIssue() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let issues = IssueLog(directory: directory),diagnostics = PerformanceDiagnostics(issues: issues)
        diagnostics.record(at: 0) { throw WorldError.invalid("Expected snapshot failure") }
        for _ in 0..<1000 where issues.issues.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(issues.occurrenceCount,1)
        XCTAssertTrue(issues.details.contains("Expected snapshot failure"))
        await issues.journal?.waitUntilIdle()
        let events = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"),encoding: .utf8)
        XCTAssertTrue(events.contains("diagnostics.snapshot_failed"))
        diagnostics.record(at: 31) { throw CancellationError() }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(issues.occurrenceCount,1)
    }

    func testReportIncludesMapQueuesCoverageAndTimingsWithoutInventingAnUnpreparedDuration() throws {
        var report = SessionReport(source: nil,camera: .zero,renderer: nil,terrain: nil,document: nil,opening: nil,saving: nil)
        var surface = MapPreparationMetrics()
        surface.requests = 2; surface.knownPixels = 256; surface.totalPixels = 512
        var sources = MapSurfaceSourceMetrics()
        sources.pending = 8; sources.dropped = 3; sources.lastQueueMilliseconds = 120
        let value = MapDiagnostics(surface: surface,history: MapHistoryMetrics(columns: 10,bytes: 40960,revision: 4,missingColumns: 2,source: sources))
        report.maps = try JSONEncoder().encode(value)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: report.encode()) as? [String: Any])
        let maps = try XCTUnwrap(json["maps"] as? [String: Any]),top = try XCTUnwrap(maps["surface"] as? [String: Any])
        XCTAssertEqual(top["knownPixels"] as? Int,256); XCTAssertEqual(top["totalPixels"] as? Int,512)
        XCTAssertNil(top["lastMilliseconds"])
        let history = try XCTUnwrap(maps["history"] as? [String: Any]),queue = try XCTUnwrap(history["source"] as? [String: Any])
        XCTAssertEqual(queue["pending"] as? Int,8); XCTAssertEqual(queue["dropped"] as? Int,3)
        XCTAssertEqual(queue["lastQueueMilliseconds"] as? Double,120)
    }
    func testOrdinaryReportPreservesStageTimingsAndDoesNotInventFrameRates() throws {
        let loading = LoadingProgress(name: "Test world",step: LoadingStep(title: "Reading"),at: 10)
        loading.update(LoadingStep(title: "Textures",completed: 4,total: 4),at: 12)
        XCTAssertTrue(loading.finish(.completed,at: 15))
        XCTAssertFalse(loading.finish(.cancelled,at: 30))
        let frames = try JSONSerialization.data(withJSONObject: FrameMetrics(openedAt: 10).report())
        let report = SessionReport(source: "/test/world",camera: SIMD3(1,2,3),renderer: frames,terrain: nil,document: nil,opening: loading.snapshot,saving: nil)
        let encoded = try report.encode(at: Date(timeIntervalSince1970: 0),uptime: 100)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let opening = try XCTUnwrap(json["opening"] as? [String: Any]),rendering = try XCTUnwrap(json["rendering"] as? [String: Any])
        XCTAssertEqual(opening["outcome"] as? String,"Loaded")
        XCTAssertEqual(opening["seconds"] as? Double,5)
        let stages = try XCTUnwrap(opening["stages"] as? [[String: Any]])
        XCTAssertEqual(stages.compactMap { $0["seconds"] as? Double },[2,3])
        XCTAssertEqual(rendering["presented_frames"] as? Int,0)
        XCTAssertTrue(rendering["presented_fps"] is NSNull)
        XCTAssertEqual(json["scene_radius_blocks"] as? Int,512)
    }

    func testPerformanceSnapshotReplacesOneFileAndKeepsJournalEntries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("structura-profile-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ActionJournal(directory: directory)
        for revision in 1...3 {
            let data = try JSONSerialization.data(withJSONObject: ["revision":revision])
            journal.writePerformance(data)
            await journal.waitUntilIdle()
        }
        let file = directory.appendingPathComponent("performance.json")
        let snapshot = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Int]
        XCTAssertEqual(snapshot?["revision"],3)
        let lines = try String(contentsOf: directory.appendingPathComponent("actions.jsonl"),encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count,3)
        for line in lines {
            let event = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String]
            XCTAssertEqual(event?["kind"],"performance")
        }
        journal.writePerformance(Data(repeating: 65,count: (64 << 10)+1))
        XCTAssertEqual(try Data(contentsOf: file),try JSONSerialization.data(withJSONObject: ["revision":3]))
    }
}
