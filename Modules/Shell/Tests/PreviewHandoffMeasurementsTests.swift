import Diagnostics
import Foundation
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class PreviewHandoffMeasurementsTests: XCTestCase {
    func testOneHundredAcceptedCopiesKeepBoundedFeedbackWithoutGeometryUploads() async throws {
        try await measure(distinct: false)
    }

    func testOneHundredDistinctCopiesKeepBoundedFeedbackWithoutGeometryUploads() async throws {
        try await measure(distinct: true)
    }

    private func measure(distinct: Bool) async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let fixture = try await HandoffRenderFixture()
        let current = fixture.body.placed(at: .init(x: 12, y: 0, z: 0))
        _ = await fixture.render(preview: current, pending: false)
        let before = ProcessMemory.read()
        let warm = fixture.allocations.snapshot
        let began = ProcessInfo.processInfo.systemUptime
        let cpu = ScenarioBenchmark.cpuTime()
        func point(_ revision: Int) -> BlockPosition {
            distinct ? .init(x: (revision - 1) % 10, y: 0, z: (revision - 1) / 10) : .init(x: revision % 8, y: 0, z: 0)
        }
        for revision in 1...100 {
            await fixture.renderer.commitPreview(
                fixture.body.placed(at: point(revision)), revision: UInt64(revision), addresses: [.init(x: 0, z: 0)])
        }
        let registering = (ProcessInfo.processInfo.systemUptime - began) * 1000
        let registerCPU = ScenarioBenchmark.cpuTime() - cpu
        let bounds = await fixture.renderer.pendingPreviewBounds
        let queued = ProcessMemory.read()
        let afterCommits = fixture.allocations.snapshot
        XCTAssertEqual(bounds.count, distinct ? PreviewHandoffs.capacity : 8)
        XCTAssertEqual(afterCommits.count, warm.count)
        XCTAssertEqual(afterCommits.bytes, warm.bytes)
        var wall = [[Double](), [Double]()]
        var gpu = wall
        var frameCPU = wall
        for index in 0..<30 {
            for mode in (index % 2 == 0 ? [0, 1] : [1, 0]) {
                let cpu = ScenarioBenchmark.cpuTime()
                let frame = await fixture.render(preview: current, pending: mode == 1)
                wall[mode].append(frame.wall)
                gpu[mode].append(frame.gpu)
                frameCPU[mode].append(ScenarioBenchmark.cpuTime() - cpu)
            }
        }
        let afterFrames = fixture.allocations.snapshot
        XCTAssertEqual(afterFrames.count, warm.count)
        _ = try await fixture.renderer.install([fixture.packet((1...100).map(point))], documentRevision: 100)
        let remaining = await fixture.renderer.pendingPreviewBounds
        let ready = ProcessMemory.read()
        XCTAssertTrue(remaining.isEmpty)
        func distribution(_ values: [Double]) -> [String: Double] {
            let sorted = values.sorted()
            return ["p50": sorted[sorted.count / 2], "p95": sorted[Int(Double(sorted.count - 1) * 0.95)], "maximum": sorted.last!]
        }
        let report: [String: Any] = [
            "scenario": distinct ? "accepted-distinct-copy-bounds-100" : "accepted-copy-bounds-100", "status": "complete", "configuration": "Release",
            "scope":
                "One process, interleaved offscreen 160x120 frames with and without bounded coarse feedback; not FPS, a world-scene budget or hardware input-to-present",
            "process_id": ProcessInfo.processInfo.processIdentifier,
            "source_sha256": ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "accepted_commands": 100, "pending_bounds": bounds.count, "bounds_after_install": remaining.count,
            "register_wall_milliseconds": registering, "register_cpu_milliseconds": registerCPU,
            "warm_geometry_allocations": warm.fields, "after_commits_geometry_allocations": afterCommits.fields,
            "after_frames_geometry_allocations": afterFrames.fields,
            "frames_per_mode": 30, "without_bounds_gpu_milliseconds": distribution(gpu[0]), "with_bounds_gpu_milliseconds": distribution(gpu[1]),
            "without_bounds_frame_wall_milliseconds": distribution(wall[0]), "with_bounds_frame_wall_milliseconds": distribution(wall[1]),
            "without_bounds_process_cpu_milliseconds": distribution(frameCPU[0]), "with_bounds_process_cpu_milliseconds": distribution(frameCPU[1]),
            "memory_before": before?.fields as Any? ?? NSNull(), "memory_queued": queued?.fields as Any? ?? NSNull(),
            "memory_ready": ready?.fields as Any? ?? NSNull(),
            "memory_scope": "Three boundary snapshots; after-install also includes new terrain buffers. No phase peak or repeated-cycle retention measurement",
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-preview-handoff")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: output.appendingPathComponent(distinct ? "accepted-distinct-copy-bounds-100.json" : "accepted-copy-bounds-100.json"), options: .atomic)
        await fixture.renderer.finish()
    }
}
