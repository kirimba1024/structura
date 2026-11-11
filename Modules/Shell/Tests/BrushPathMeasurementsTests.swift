import Diagnostics
import Editing
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class BrushPathMeasurementsTests: XCTestCase {
    func testTenThousandQueuedSamplesKeepThePathAndBoundInputWork() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let began = expectation(description: "Measured stroke read held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try BrushPathFixture(gate: gate)
        let editing = fixture.editing
        let points = [(8, 8), (24, 8), (24, 24), (8, 24)]
        editing.beginStroke(fixture.ray(8, 8))
        await fulfillment(of: [began], timeout: 3)
        let before = ProcessMemory.read()
        let cpu = ScenarioBenchmark.cpuTime()
        var samples: [Double] = []
        samples.reserveCapacity(9999)
        let enqueuedAt = ProcessInfo.processInfo.systemUptime
        for index in 1..<10_000 {
            let point = points[index % points.count]
            let ray = fixture.ray(point.0, point.1)
            let started = ProcessInfo.processInfo.systemUptime
            editing.sampleStroke(ray)
            samples.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
        }
        let queued = ProcessMemory.read()
        let queueCount = editing.strokeSamples.count
        let queueStorage = editing.strokeSamples.storageBytes
        let enqueueMilliseconds = (ProcessInfo.processInfo.systemUptime - enqueuedAt) * 1000
        editing.releaseStroke()
        let releasedAt = ProcessInfo.processInfo.systemUptime
        await gate.release()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        let readyMilliseconds = (ProcessInfo.processInfo.systemUptime - releasedAt) * 1000
        let after = ProcessMemory.read()
        let cpuMilliseconds = ScenarioBenchmark.cpuTime() - cpu
        let expected = fixture.expected.union((8...24).map { BlockPosition(x: 8, y: 0, z: $0) })
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.cells, expected)
        XCTAssertEqual(fixture.previews.count, 1)
        XCTAssertEqual(editing.strokeSamples.count, 0)
        XCTAssertEqual(editing.strokeSamples.storageBytes, 0)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let sorted = samples.sorted()
        func percentile(_ fraction: Double) -> Double { sorted[Int(Double(sorted.count - 1) * fraction)] }
        let distribution: [String: Any] = [
            "count": sorted.count, "p50": percentile(0.5), "p95": percentile(0.95), "p99": percentile(0.99), "maximum": sorted.last!,
        ]
        XCTAssertLessThanOrEqual(percentile(0.95), 1)
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-brush-path")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let report: [String: Any] = [
            "status": "complete", "scenario": "brush-path-10000-blocked-read", "process_id": ProcessInfo.processInfo.processIdentifier,
            "scope": "Headless CPU input burst and exact preview readiness; no window, GPU frame or hardware input-to-present measurement",
            "source_sha256": ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "input_samples": 10_000, "queued_samples": queueCount, "queue_capacity": BrushStrokeSamples.capacity, "batch_size": BrushStrokeSamples.batchSize,
            "queued_storage_bytes": queueStorage, "ready_storage_bytes": editing.strokeSamples.storageBytes,
            "enqueue_milliseconds": enqueueMilliseconds, "sample_handler_milliseconds": distribution, "released_to_ready_milliseconds": readyMilliseconds,
            "cpu_milliseconds": cpuMilliseconds, "exact_preview_publications": fixture.previews.count, "expected_cells": expected.count,
            "memory_before": before?.fields as Any? ?? NSNull(), "memory_queued": queued?.fields as Any? ?? NSNull(),
            "memory_ready": after?.fields as Any? ?? NSNull(),
            "memory_scope": "Three boundary snapshots; peak is unknown. Includes the benchmark sample array and exact preview.",
            "configuration": "Release", "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: output.appendingPathComponent("brush-path-10000.json"), options: .atomic)
        editing.cancelStroke()
        await editing.finish()
    }
}
