import Foundation

package struct RendererReport: Sendable {
    package var runtime: [RuntimeProfile] = []
    package var hitches: [FrameHitch] = []
    package var indexBytes = 0
    package let metrics: FrameMetrics
    package let documentRevision: UInt64
    package let pendingReplacements: Int
    package let objectAtlasBytes: Int
    package let objectQuads: Int
    package let modelBytes: Int
    package let geometryBytes: Int
    package let residentColumns: Int
    package let physicalMemory: UInt64
    package let workingSet: UInt64
    package let viewport: [Int]
    package let inFlight: Int
    package let capturePending: Bool
    package let device: String
    package let error: String?

    package func encode() throws -> Data {
        var report = metrics.report()
        for key in [
            "presented_fps", "presented_span_seconds", "frame_interval_p50_ms", "frame_interval_p95_ms", "frame_interval_p99_ms", "frame_interval_max_ms",
            "frame_interval_samples",
        ] {
            report["session_" + key] = report.removeValue(forKey: key)
        }
        report["session_frame_scope"] =
            "Whole session, including flight, idle limits and background. Use recent_frames for rates and timings separated by mode."
        report["recent_frames"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(runtime))
        let ordered = hitches.sorted { $0.cost == $1.cost ? $0.at > $1.at : $0.cost > $1.cost }
        report["recent_hitches"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ordered))
        report["hitch_scope"] =
            "up to 32 worst seconds in the last 120 s, largest first; work >= max(16.67 ms, target frame budget) or gap >= max(25 ms, 1.5 target intervals); cadence changes start a new segment; times use system uptime"
        report["frame_timing_scope"] =
            "seconds of system uptime; frame id is local to this renderer; presentation gaps attach only the same frame; missing samples stay absent"
        report["recent_window_seconds"] = RuntimeMetrics.window
        report["recent_frame_scope"] =
            "Up to 5 s per activity, target FPS and presentation state. The observed period is p50 of the presentation intervals within visits."
        report["cpu_stages_unit"] = "milliseconds; elapsed on submitting thread; queue is wait time"
        report["gpu_scope"] = "whole command buffer; per-stage GPU attribution requires a Metal capture"
        report["gpu_index_bytes"] = indexBytes
        report["quad_vertices"] = 4
        report["document_revision"] = documentRevision
        report["pending_replacements"] = pendingReplacements
        report["gpu_object_atlas_bytes"] = objectAtlasBytes
        report["object_quads"] = objectQuads
        report["gpu_model_bytes"] = modelBytes
        report["terrain_detail"] = "exact"
        report["gpu_geometry_bytes"] = geometryBytes
        report["resident_columns"] = residentColumns
        report["physical_memory_bytes"] = physicalMemory
        report["recommended_gpu_working_set_bytes"] = workingSet
        report["viewport_pixels"] = viewport
        report["gpu_in_flight"] = inFlight
        report["capture_pending"] = capturePending
        report["gpu_device"] = device
        report["capture_or_gpu_error"] = error as Any? ?? NSNull()
        return try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    }
    package init(
        metrics: FrameMetrics, documentRevision: UInt64, pendingReplacements: Int, objectAtlasBytes: Int, objectQuads: Int, modelBytes: Int, geometryBytes: Int,
        residentColumns: Int, physicalMemory: UInt64, workingSet: UInt64, viewport: [Int], inFlight: Int, capturePending: Bool, device: String, error: String?
    ) {
        self.metrics = metrics
        self.documentRevision = documentRevision
        self.pendingReplacements = pendingReplacements
        self.objectAtlasBytes = objectAtlasBytes
        self.objectQuads = objectQuads
        self.modelBytes = modelBytes
        self.geometryBytes = geometryBytes
        self.residentColumns = residentColumns
        self.physicalMemory = physicalMemory
        self.workingSet = workingSet
        self.viewport = viewport
        self.inFlight = inFlight
        self.capturePending = capturePending
        self.device = device
        self.error = error
    }
}
