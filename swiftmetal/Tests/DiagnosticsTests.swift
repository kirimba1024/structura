import XCTest
@testable import Structura

final class DiagnosticsTests: XCTestCase {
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
            await journal.writePerformance(data)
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
        await journal.writePerformance(Data(repeating: 65,count: (64 << 10)+1))
        XCTAssertEqual(try Data(contentsOf: file),try JSONSerialization.data(withJSONObject: ["revision":3]))
    }
}
