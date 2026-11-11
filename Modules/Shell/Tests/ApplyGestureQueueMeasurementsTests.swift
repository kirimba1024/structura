import Diagnostics
import Document
import Editing
import Foundation
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class ApplyGestureQueueMeasurementsTests: XCTestCase {
    func testTwentyGesturesAndTenThousandSamplesDuringApply() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let fixture = try BrushPathFixture()
        let editing = fixture.editing
        editing.setApplyImmediately(true)
        let began = expectation(description: "Measured Apply held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let seed = RegionEdit(selection: BlockSelection(.zero, .zero), state: .air)
        editing.perform(label: "Preceding Apply") { document, id in
            await gate.wait()
            return try await document.edit([seed], label: "Preceding Apply", id: id)
        }
        await fulfillment(of: [began], timeout: 3)
        let before = ProcessMemory.read()
        let cpu = ScenarioBenchmark.cpuTime()
        var timings: [Double] = []
        timings.reserveCapacity(10_020)
        var expected: Set<BlockPosition> = [.zero]
        let enqueuedAt = ProcessInfo.processInfo.systemUptime
        for gesture in 0..<20 {
            let x = 4 + gesture % 5 * 10
            let z = 4 + gesture / 5 * 10
            let points = [(x, z), (x + 2, z), (x + 2, z + 2), (x, z + 2)]
            for sample in 0..<500 {
                let point = points[sample % 4]
                let ray = fixture.ray(point.0, point.1)
                let started = ProcessInfo.processInfo.systemUptime
                if sample == 0 { editing.beginStroke(ray) } else { editing.sampleStroke(ray) }
                timings.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            }
            let released = ProcessInfo.processInfo.systemUptime
            editing.releaseStroke(fixture.ray(x, z))
            timings.append((ProcessInfo.processInfo.systemUptime - released) * 1000)
            for step in 0...2 {
                expected.formUnion([
                    BlockPosition(x: x + step, y: 0, z: z), .init(x: x + step, y: 0, z: z + 2),
                    .init(x: x, y: 0, z: z + step), .init(x: x + 2, y: 0, z: z + step),
                ])
            }
        }
        let enqueueMilliseconds = (ProcessInfo.processInfo.systemUptime - enqueuedAt) * 1000
        let queued = ProcessMemory.read()
        let gestures = editing.pendingBrushGestures
        let samples = editing.pendingBrushSamples
        XCTAssertEqual(gestures, 20)
        XCTAssertEqual(samples, 10_020)
        let released = ProcessInfo.processInfo.systemUptime
        await gate.release()
        await editing.waitForBrushGestures()
        let readyMilliseconds = (ProcessInfo.processInfo.systemUptime - released) * 1000
        let after = ProcessMemory.read()
        let cpuMilliseconds = ScenarioBenchmark.cpuTime() - cpu
        let value = try await editing.document.readSelection(fixture.area)
        for z in 0..<64 {
            for x in 0..<64 {
                let point = BlockPosition(x: x, y: 0, z: z)
                XCTAssertEqual(value.state(point)?.name, point == .zero ? "minecraft:air" : expected.contains(point) ? "minecraft:dirt" : "minecraft:stone")
            }
        }
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 21)
        XCTAssertEqual(editing.pendingBrushGestures, 0)
        XCTAssertEqual(editing.pendingBrushSamples, 0)
        let sorted = timings.sorted()
        func percentile(_ value: Double) -> Double { sorted[Int(Double(sorted.count - 1) * value)] }
        XCTAssertLessThanOrEqual(percentile(0.95), 1)
        let report: [String: Any] = [
            "status": "complete", "scenario": "twenty-gestures-10000-samples-during-apply", "configuration": "Release",
            "scope":
                "Headless delivered rays while a preceding Apply is held; exact data and separate history entries; no drawn frame or hardware input-to-present",
            "process_id": ProcessInfo.processInfo.processIdentifier,
            "source_sha256": ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "queued_gestures": gestures, "queued_samples": samples, "sample_capacity": BrushStrokeSamples.capacity,
            "enqueue_milliseconds": enqueueMilliseconds, "released_to_exact_milliseconds": readyMilliseconds,
            "handler_milliseconds": ["p50": percentile(0.5), "p95": percentile(0.95), "p99": percentile(0.99), "maximum": sorted.last ?? 0],
            "cpu_milliseconds": cpuMilliseconds, "history_entries": history.entries.count,
            "memory_before": before?.fields as Any? ?? NSNull(), "memory_queued": queued?.fields as Any? ?? NSNull(),
            "memory_ready": after?.fields as Any? ?? NSNull(),
            "memory_scope": "Three boundary samples, including the timing array; this is not a peak or a retention measurement",
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-apply-gestures")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: output.appendingPathComponent("apply-gestures.json"), options: .atomic)
        await editing.finish()
    }
}
