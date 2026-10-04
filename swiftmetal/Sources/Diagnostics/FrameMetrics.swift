import Foundation
import Darwin

struct FrameMetrics: Sendable {
    let openedAt: Double
    var firstTerrain: Double?
    private var earliestPresentation: Double?
    private var latestPresentation: Double?
    var frames = 0
    var terrainFrames = 0
    var presentations = MetricWindow()
    var gpu = MetricWindow()
    var cpu = MetricWindow()
    var input = MetricWindow()
    var dropped = 0

    mutating func presented(at time: Double, terrain: Bool, inputAt: Double?) {
        guard time.isFinite,time > 0 else { dropped += 1; return }
        earliestPresentation = min(earliestPresentation ?? time,time)
        latestPresentation = max(latestPresentation ?? time,time)
        presentations.append(time)
        frames += 1
        if terrain {
            terrainFrames += 1
            firstTerrain = min(firstTerrain ?? .infinity,(time-openedAt)*1000)
        }
        if let inputAt,inputAt.isFinite,time >= inputAt { input.append((time-inputAt)*1000) }
    }

    func report() -> [String: Any] {
        func percentile(_ values: [Double], _ quantile: Double) -> Any {
            guard !values.isEmpty else { return NSNull() }
            let sorted = values.sorted()
            return sorted[min(sorted.count-1,Int(Double(sorted.count-1)*quantile))]
        }
        let ordered = presentations.values.sorted()
        let intervals = zip(ordered.dropFirst(),ordered).map { ($0-$1)*1000 }
        let span = (latestPresentation ?? 0)-(earliestPresentation ?? 0)
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        return ["first_terrain_presented_ms": firstTerrain as Any? ?? NSNull(), "presented_frames": frames,
                "terrain_frames": terrainFrames, "unpresented_callbacks": dropped,
                "presented_span_seconds": span, "presented_fps": span > 0 ? Double(frames-1)/span as Any : NSNull(),
                "frame_interval_p50_ms": percentile(intervals,0.5), "frame_interval_max_ms": intervals.max() as Any? ?? NSNull(),
                "frame_interval_p95_ms": percentile(intervals,0.95), "frame_interval_p99_ms": percentile(intervals,0.99),
                "gpu_p50_ms": percentile(gpu.values,0.5), "gpu_p95_ms": percentile(gpu.values,0.95),
                "encode_p50_ms": percentile(cpu.values,0.5), "encode_p95_ms": percentile(cpu.values,0.95),
                "input_to_present_p95_ms": percentile(input.values,0.95), "input_samples": input.count,
                "sample_window_capacity": MetricWindow.capacity,
                "max_rss_bytes": usage.ru_maxrss]
    }
}

struct MetricWindow: Sendable {
    static let capacity = 20_000
    private(set) var values: [Double] = []
    private var next = 0
    var count: Int { values.count }

    mutating func append(_ value: Double) {
        guard value.isFinite else { return }
        if values.count < Self.capacity { values.append(value) }
        else { values[next] = value }
        next = (next+1)%Self.capacity
    }
}
