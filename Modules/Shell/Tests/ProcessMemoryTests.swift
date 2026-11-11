import Diagnostics
import Meshing
import XCTest

@testable import Shell

final class ProcessMemoryTests: XCTestCase {
    func testReportUsesTheProcessMemorySnapshotAndPreservesUnknownValues() throws {
        var report = SessionReport(source: nil, camera: .zero, renderer: nil, terrain: nil, document: nil, opening: nil, saving: nil)
        let unavailable = try XCTUnwrap(JSONSerialization.jsonObject(with: report.encode()) as? [String: Any])
        XCTAssertTrue(unavailable["process_memory"] is NSNull)
        report.memory = ProcessMemory(residentBytes: 100, peakResidentBytes: 200, footprintBytes: 150, compressedBytes: 30, virtualBytes: 1000)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: report.encode()) as? [String: Any])
        let memory = try XCTUnwrap(encoded["process_memory"] as? [String: NSNumber])
        XCTAssertEqual(memory["rss_bytes"]?.uint64Value, 100)
        XCTAssertEqual(memory["peak_rss_bytes"]?.uint64Value, 200)
        XCTAssertEqual(memory["physical_footprint_bytes"]?.uint64Value, 150)
        XCTAssertEqual(memory["compressed_bytes"]?.uint64Value, 30)
        XCTAssertEqual(memory["virtual_bytes"]?.uint64Value, 1000)
    }

    func testTheRunningProcessHasAValidMemoryMeasurement() throws {
        let memory = try XCTUnwrap(ProcessMemory.read())
        XCTAssertGreaterThan(memory.residentBytes, 0)
        XCTAssertGreaterThanOrEqual(memory.peakResidentBytes, memory.residentBytes)
        XCTAssertGreaterThan(memory.footprintBytes, 0)
        XCTAssertGreaterThanOrEqual(memory.virtualBytes, memory.residentBytes)
    }
}
