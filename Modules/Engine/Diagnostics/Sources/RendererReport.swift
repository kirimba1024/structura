import Foundation

package struct RendererReport: Sendable {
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
    package init(metrics: FrameMetrics, documentRevision: UInt64, pendingReplacements: Int, objectAtlasBytes: Int, objectQuads: Int, modelBytes: Int, geometryBytes: Int, residentColumns: Int, physicalMemory: UInt64, workingSet: UInt64, viewport: [Int], inFlight: Int, capturePending: Bool, device: String, error: String?) {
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
