import Diagnostics
import Document
import Editing
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class StructureStrokeMeasurementsTests: XCTestCase {
    func testTenThousandStructureSamplesWhileTheSurfaceReadIsHeld() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let began = expectation(description: "Structure surface read held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try structurePathFixture(gate: gate)
        let editing = fixture.editing
        let points = [(8, 8), (16, 8), (16, 16), (8, 16)]
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        await fulfillment(of: [began], timeout: 3)
        let before = ProcessMemory.read()
        let cpu = ScenarioBenchmark.cpuTime()
        var timings: [Double] = []
        let beganEnqueuing = ProcessInfo.processInfo.systemUptime
        for index in 1..<10_000 {
            let point = points[index % points.count]
            let ray = fixture.ray(point.0, point.1)
            let began = ProcessInfo.processInfo.systemUptime
            editing.sampleStructureStroke(ray)
            timings.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
        }
        editing.releaseStructureStroke(fixture.ray(8, 8))
        let enqueuing = (ProcessInfo.processInfo.systemUptime - beganEnqueuing) * 1000
        let queued = ProcessMemory.read()
        let queueCount = editing.placement.pendingStructureSamples
        let queueStorage = editing.placement.structureSampleStorageBytes
        let released = ProcessInfo.processInfo.systemUptime
        await gate.release()
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        let ready = (ProcessInfo.processInfo.systemUptime - released) * 1000
        let after = ProcessMemory.read()
        guard case .stamps(let plan) = editing.preview else { return XCTFail(editing.statusModel.message) }
        let origins = plan.edits.map { [$0.selection.lower.x, $0.selection.lower.y, $0.selection.lower.z] }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let sorted = timings.sorted()
        func percentile(_ value: Double) -> Double { sorted[Int(Double(sorted.count - 1) * value)] }
        let report: [String: Any] = [
            "scenario": "structure-stroke-10000-held-surface", "status": "complete", "configuration": "Release",
            "scope": "Headless delivered-ray burst, CPU preparation and preview readiness; no drawn frame or hardware input-to-present",
            "process_id": ProcessInfo.processInfo.processIdentifier,
            "source_sha256": ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "samples": 10_001, "expected_origins": 32, "observed_origins": origins,
            "queued_samples": queueCount, "queued_storage_bytes": queueStorage, "ready_storage_bytes": editing.placement.structureSampleStorageBytes,
            "enqueue_milliseconds": enqueuing, "released_to_exact_milliseconds": ready,
            "sample_handler_milliseconds": ["p50": percentile(0.5), "p95": percentile(0.95), "p99": percentile(0.99), "maximum": sorted.last!],
            "cpu_milliseconds": ScenarioBenchmark.cpuTime() - cpu, "exact_preview_publications": fixture.previews.count,
            "memory_before": before?.fields as Any? ?? NSNull(), "memory_queued": queued?.fields as Any? ?? NSNull(),
            "memory_ready": after?.fields as Any? ?? NSNull(),
            "memory_scope": "Three boundary snapshots, including the sample array; no phase peak or repeated-cycle retention measurement",
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-structure-stroke")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("structure-stroke-10000.json"), options: .atomic)
        editing.cancel()
        await editing.finish()
    }
}

@MainActor func structurePathFixture(gate: BrushPathReadGate? = nil, previewGate: BrushPathReadGate? = nil) throws -> BrushPathFixture {
    let fixture = try BrushPathFixture(gate: gate, previewGate: previewGate)
    let editing = fixture.editing
    editing.retainClipboard(
        BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:dirt", properties: [:])], indices: [0], objects: []))
    editing.paste(stamping: true)
    editing.placement.spacing = 1
    editing.setApplyImmediately(false)
    return fixture
}
