import Diagnostics
import Meshing
import TestSupport
import Voxel
import XCTest

final class FrameMetricsTests: XCTestCase {
    func testPresentedRateIncludesLongGapsAndReorderedCallbacks() throws {
        var metrics = FrameMetrics(openedAt: 10)
        metrics.presented(at: 10.5, terrain: true, inputAt: nil)
        metrics.presented(at: 0, terrain: true, inputAt: nil)
        metrics.presented(at: 12.5, terrain: true, inputAt: nil)
        metrics.presented(at: 10.51, terrain: true, inputAt: nil)
        let report = metrics.report()
        XCTAssertEqual(report["presented_frames"] as? Int, 3)
        XCTAssertEqual(report["unpresented_callbacks"] as? Int, 1)
        XCTAssertEqual(try XCTUnwrap(report["presented_fps"] as? Double), 1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(report["presented_span_seconds"] as? Double), 2, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(report["frame_interval_max_ms"] as? Double), 1990, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(report["first_terrain_presented_ms"] as? Double), 500, accuracy: 0.0001)
    }

    func testPresentedRateCoversTheRunAfterTheIntervalSampleLimit() throws {
        var metrics = FrameMetrics(openedAt: 0)
        for frame in 1...20000 { metrics.presented(at: Double(frame) / 100, terrain: true, inputAt: nil) }
        metrics.presented(at: 1000, terrain: true, inputAt: nil)
        XCTAssertEqual(metrics.presentations.count, 20000)
        let report = metrics.report()
        XCTAssertEqual(try XCTUnwrap(report["presented_fps"] as? Double), 20000 / 999.99, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(report["presented_span_seconds"] as? Double), 999.99, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(report["frame_interval_max_ms"] as? Double), 800_000, accuracy: 0.0001)
    }

    func testTimingSamplesFollowRecentFramesInLongSessions() throws {
        var metrics = FrameMetrics(openedAt: 0)
        for frame in 1...40_000 {
            let recent = frame > 20_000
            metrics.gpu.append(recent ? 8 : 1)
            metrics.cpu.append(recent ? 4 : 1)
            metrics.presented(at: Double(frame), terrain: true, inputAt: Double(frame) - (recent ? 0.05 : 0.01))
        }
        let report = metrics.report()
        XCTAssertEqual(metrics.gpu.count, 20_000)
        XCTAssertEqual(metrics.input.count, 20_000)
        XCTAssertEqual(try XCTUnwrap(report["gpu_p95_ms"] as? Double), 8)
        XCTAssertEqual(try XCTUnwrap(report["encode_p95_ms"] as? Double), 4)
        XCTAssertEqual(try XCTUnwrap(report["input_to_present_p95_ms"] as? Double), 50, accuracy: 0.0001)
    }

    func testNoRateIsReportedWithoutTwoDifferentPresentationTimes() {
        var metrics = FrameMetrics(openedAt: 10)
        XCTAssertTrue(metrics.report()["presented_fps"] is NSNull)
        metrics.presented(at: 10.5, terrain: false, inputAt: nil)
        metrics.presented(at: 10.5, terrain: false, inputAt: nil)
        XCTAssertTrue(metrics.report()["presented_fps"] is NSNull)
    }
}
