import Foundation

struct RendererReport: Sendable {
    let metrics: FrameMetrics
    let documentRevision: UInt64
    let pendingReplacements: Int
    let objectAtlasBytes: Int
    let objectQuads: Int
    let modelBytes: Int
    let geometryBytes: Int
    let residentColumns: Int
    let physicalMemory: UInt64
    let workingSet: UInt64
    let viewport: [Int]
    let inFlight: Int
    let capturePending: Bool
    let device: String
    let error: String?

    func encode() throws -> Data {
        var report = metrics.report()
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
        return try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys])
    }
}
