import Diagnostics
import Editing
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class CursorFollowMeasurementsTests: XCTestCase {
    func testTwoHundredRaysWhileTheNextSurfaceReadIsHeld() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let began = expectation(description: "Next surface column held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try CursorFollowFixture(gate: gate)
        let editing = fixture.editing
        await fixture.warm()
        let warm = fixture.allocations.snapshot
        let before = ProcessMemory.read()
        let reads = fixture.reads.count
        editing.trackPlacement(fixture.ray(128))
        await fulfillment(of: [began], timeout: 5)
        var timings: [Double] = []
        var buffers = Set<ObjectIdentifier>()
        var fresh = 0
        let cpu = ScenarioBenchmark.cpuTime()
        let started = ProcessInfo.processInfo.systemUptime
        for x in 130..<330 {
            let ray = fixture.ray(x)
            let began = ProcessInfo.processInfo.systemUptime
            editing.trackPlacement(ray)
            timings.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
            if editing.presentedPreview?.proposal.placement?.origin.x == x { fresh += 1 }
            if let buffer = fixture.renderer.resolvePreview(editing.presentedPreview?.render)?.geometry?.buffer { buffers.insert(ObjectIdentifier(buffer)) }
        }
        let tracking = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let queued = ProcessMemory.read()
        let blocked = fixture.allocations.snapshot
        let blockedReads = fixture.reads.count - reads
        let unchanged = await editing.document.history()
        XCTAssertTrue(unchanged.entries.isEmpty)
        let released = ProcessInfo.processInfo.systemUptime
        await gate.release()
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        let ready = (ProcessInfo.processInfo.systemUptime - released) * 1000
        let after = ProcessMemory.read()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 329, y: 5, z: 0))
        let sorted = timings.sorted()
        func percentile(_ fraction: Double) -> Double { sorted[Int(Double(sorted.count - 1) * fraction)] }
        let report: [String: Any] = [
            "scenario": "follow-cursor-200-held-surface", "status": "complete", "configuration": "Release",
            "scope": "Delivered rays and prepared Metal buffers; no drawn frame or hardware input-to-present",
            "source_sha256": ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "process_id": ProcessInfo.processInfo.processIdentifier, "clipboard_cells": 26_488, "ray_samples": 200,
            "fresh_pose_samples": fresh, "visible_geometry_buffers": buffers.count, "tracking_milliseconds": tracking,
            "handler_milliseconds": ["p50": percentile(0.5), "p95": percentile(0.95), "p99": percentile(0.99), "maximum": sorted.last!],
            "released_to_exact_milliseconds": ready, "cpu_milliseconds": ScenarioBenchmark.cpuTime() - cpu,
            "warm_geometry_allocations": warm.fields, "blocked_geometry_allocations": blocked.fields, "blocked_source_reads": blockedReads,
            "memory_before": before?.fields as Any? ?? NSNull(), "memory_blocked": queued?.fields as Any? ?? NSNull(),
            "memory_ready": after?.fields as Any? ?? NSNull(), "memory_scope": "Three boundary snapshots; no phase peak or repeated-cycle retention",
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-cursor-follow")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("cursor-follow-200.json"), options: .atomic)
        await fixture.finish()
    }
}
