import Concurrency
import Darwin
import Foundation

package struct FrameMetrics: Sendable {
    package let openedAt: Double
    package let mode: DiagnosticMode
    package var firstTerrain: Double?
    private var earliestPresentation: Double?
    private var latestPresentation: Double?
    package var frames = 0
    package var terrainFrames = 0
    package var presentations: MetricWindow
    package var gpu: MetricWindow
    package var cpu: MetricWindow
    package var input: MetricWindow
    package var dropped = 0
    private var latestInput: Double?
    package private(set) var reorderedInputs = 0

    package init(openedAt: Double, mode: DiagnosticMode = .normal) {
        self.openedAt = openedAt
        self.mode = mode
        presentations = MetricWindow(reserve: mode != .off)
        gpu = MetricWindow(reserve: mode != .off)
        cpu = MetricWindow(reserve: mode != .off)
        input = MetricWindow(reserve: mode != .off)
    }

    package mutating func presented(at time: Double, terrain: Bool, inputAt: Double?) {
        guard mode != .off else { return }
        guard time.isFinite, time > 0 else {
            dropped += 1
            return
        }
        earliestPresentation = min(earliestPresentation ?? time, time)
        latestPresentation = max(latestPresentation ?? time, time)
        presentations.append(time)
        frames += 1
        if terrain {
            terrainFrames += 1
            firstTerrain = min(firstTerrain ?? .infinity, (time - openedAt) * 1000)
        }
        if let inputAt, inputAt.isFinite, time >= inputAt {
            if inputAt > (latestInput ?? -.infinity) {
                input.append((time - inputAt) * 1000)
                latestInput = inputAt
            } else if inputAt == latestInput {
                input.lowerLast(to: (time - inputAt) * 1000)
            } else {
                reorderedInputs += 1
            }
        }
    }

    package func report() -> [String: Any] {
        let ordered = presentations.values.sorted()
        let intervals = zip(ordered.dropFirst(), ordered).map { ($0 - $1) * 1000 }
        let frame = MetricSummary(intervals)
        let gpu = MetricSummary(gpu.values)
        let cpu = MetricSummary(cpu.values)
        let input = MetricSummary(input.values)
        let span = (latestPresentation ?? 0) - (earliestPresentation ?? 0)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [
            "first_terrain_presented_ms": firstTerrain as Any? ?? NSNull(), "presented_frames": frames,
            "terrain_frames": terrainFrames, "unpresented_callbacks": dropped,
            "presented_span_seconds": span, "presented_fps": span > 0 ? Double(frames - 1) / span as Any : NSNull(),
            "diagnostic_mode": mode.rawValue, "sample_window_start_seconds": ordered.first as Any? ?? NSNull(),
            "sample_window_end_seconds": ordered.last as Any? ?? NSNull(),
            "frame_interval_p50_ms": frame.percentile(0.5), "frame_interval_max_ms": frame.maximum,
            "frame_interval_p95_ms": frame.percentile(0.95), "frame_interval_p99_ms": frame.count >= 1000 ? frame.percentile(0.99) : NSNull(),
            "frame_interval_samples": frame.count, "gpu_samples": gpu.count, "encode_samples": cpu.count,
            "gpu_p50_ms": gpu.percentile(0.5), "gpu_p95_ms": gpu.percentile(0.95),
            "encode_p50_ms": cpu.percentile(0.5), "encode_p95_ms": cpu.percentile(0.95),
            "input_to_present_p95_ms": input.percentile(0.95), "input_samples": input.count, "input_reordered_callbacks": reorderedInputs,
            "sample_window_capacity": MetricWindow.capacity,
            "max_rss_bytes": usage.ru_maxrss,
        ]
    }
}

package struct MetricWindow: Sendable {
    package static let capacity = 20_000
    package private(set) var values: [Double] = []
    private var next = 0
    package var count: Int { values.count }

    package init(reserve: Bool = true) { if reserve { values.reserveCapacity(Self.capacity) } }

    package mutating func append(_ value: Double) {
        guard value.isFinite else { return }
        if values.count < Self.capacity { values.append(value) } else { values[next] = value }
        next = (next + 1) % Self.capacity
    }

    package mutating func lowerLast(to value: Double) {
        guard !values.isEmpty else { return }
        let index = (next + Self.capacity - 1) % Self.capacity
        values[index] = min(values[index], value)
    }
}

package struct MetricSummary {
    private let sorted: [Double]
    package var count: Int { sorted.count }
    package var maximum: Any { sorted.last as Any? ?? NSNull() }
    package init(_ values: [Double]) { sorted = values.sorted() }

    package func percentile(_ quantile: Double) -> Any { value(at: quantile) as Any? ?? NSNull() }

    func value(at quantile: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * quantile))]
    }
}
