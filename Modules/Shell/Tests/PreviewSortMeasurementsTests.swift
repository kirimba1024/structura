import Darwin
import Foundation
import Metal
import QuartzCore
import RenderStyle
import TestSupport
import XCTest

@testable import Rendering

@MainActor final class PreviewSortMeasurementsTests: XCTestCase {
    func testLargeTransparentPreviewSort() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_RAILS_OUTPUT"] else { throw XCTSkip("Explicit preview sort measurement") }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let count = 131_072
        let geometry = try XCTUnwrap(device.makeBuffer(length: count * 4, options: .storageModeShared))
        let words = geometry.contents().assumingMemoryBound(to: UInt32.self)
        let centers = (0..<count).map { index -> SIMD4<Float> in
            words[index] = UInt32(index)
            let shuffled = index * 65_537 % count
            return SIMD4(Float(shuffled % 512), 0, Float(shuffled / 512), Float(bitPattern: UInt32(index % 3)))
        }
        let preparation = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let order = try XCTUnwrap(
            BlendOrder.prepare(centers: centers, sources: (0..<count).map(UInt32.init), geometry: geometry, stride: 4, slots: 3, device: device))
        let preparationCPU = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - preparation) / 1_000_000
        var samples: [Double] = []
        for index in 0..<27 {
            let angle = Double(index) * 0.03
            let camera = CameraFrame(
                right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0),
                forward: .init(Float(sin(angle)), 0, Float(cos(angle)), 0), projection: .init(1, 1, 0.05, 0))
            let draw = try XCTUnwrap(order.ordered(slot: index % 3, origin: .zero, camera: camera))
            XCTAssertEqual(draw.count, count)
            if index >= 3 { samples.append(draw.cpuMilliseconds) }
        }
        let sorted = samples.sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let result: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier, "faces": count, "samples_cpu_ms": samples,
            "prepare_cpu_ms": preparationCPU, "p50_cpu_ms": sorted[sorted.count / 2], "p95_cpu_ms": p95, "budget_cpu_ms": 2,
            "status": p95 <= 2 ? "within-budget" : "over-budget", "resident_order_bytes": order.byteCount,
            "scope": "One Release process, three warmup and 24 camera directions; CPU transparency ordering only, no frame-rate or input-latency claim",
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}
