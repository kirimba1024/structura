import Concurrency
import Diagnostics
import Document
import Foundation
import Meshing
import Streaming
import WorldFiles
import WorldModel

enum MetalRuntimeDiagnostics {
    static let environment = ProcessInfo.processInfo.environment.filter {
        ["MTL_DEBUG_LAYER", "MTL_SHADER_VALIDATION", "MTL_CAPTURE_ENABLED"].contains($0.key)
    }
    static var active: [String] { active(in: environment) }
    static func active(in environment: [String: String]) -> [String] {
        [("MTL_DEBUG_LAYER", "API Validation"), ("MTL_SHADER_VALIDATION", "Shader Validation"), ("MTL_CAPTURE_ENABLED", "Frame Capture")].compactMap {
            key, name in
            guard let value = environment[key], !value.isEmpty, !["0", "false", "no", "off"].contains(value.lowercased()) else { return nil }
            return name
        }
    }
}

struct SessionReport: Sendable {
    let source: String?
    let camera: SIMD3<Double>
    let renderer: Data?
    let terrain: StreamingStatus?
    let document: DocumentPresentation?
    let opening: LoadingProgress.Snapshot?
    let saving: LoadingProgress.Snapshot?
    var memory: ProcessMemory? = nil
    var maps: Data? = nil
    var execution: WorkReport? = nil
    var journal: JournalStatistics? = nil
    var issueOccurrences = 0
    var mainThread: MainThreadStatistics?

    func encode(at date: Date = Date(), uptime: Double = ProcessInfo.processInfo.systemUptime) throws -> Data {
        var report: [String: Any] = [
            "format": 2, "time": date.ISO8601Format(), "source": source as Any? ?? NSNull(),
            "camera": [camera.x, camera.y, camera.z], "scene_radius_blocks": TerrainRange.blocks,
        ]
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        report["environment"] = [
            "version": info["CFBundleShortVersionString"] as? String ?? "unknown",
            "build": info["CFBundleVersion"] as? String ?? "unknown", "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "processors": ProcessInfo.processInfo.processorCount, "active_processors": ProcessInfo.processInfo.activeProcessorCount,
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue, "configuration": configuration,
        ]
        report["execution"] = try execution.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } ?? NSNull()
        report["metal_diagnostics"] = MetalRuntimeDiagnostics.environment
        report["journal"] = try journal.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } ?? NSNull()
        report["issue_occurrences"] = issueOccurrences
        report["main_thread"] = try mainThread.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } ?? NSNull()
        report["process_memory"] = memory?.fields as Any? ?? NSNull()
        report["maps"] = try maps.map { try JSONSerialization.jsonObject(with: $0) } ?? NSNull()
        if let renderer { report["rendering"] = try JSONSerialization.jsonObject(with: renderer) }
        if let terrain {
            report["products"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(terrain.products))
            report["terrain"] =
                [
                    "loaded": terrain.loaded, "requested": terrain.requested, "missing": terrain.missing, "failed": terrain.failed, "active": terrain.active,
                    "reads": terrain.readCount, "reused": terrain.reuseCount, "mesh_ms": terrain.meshMilliseconds, "cpu_bytes": terrain.cpuBytes,
                    "complete_radius_ms": terrain.completeRadiusMilliseconds as Any? ?? NSNull(), "errors": Array(terrain.errors.prefix(32)),
                ] as [String: Any]
        }
        if let document {
            report["document"] =
                [
                    "revision": document.status.revision, "dirty": document.status.isDirty, "editing": document.status.busy,
                    "saving": document.status.saving, "edited_pages": document.status.editedPages, "history_cursor": document.history.cursor,
                    "history_count": document.history.entries.count, "saved_cursor": document.history.savedCursor as Any? ?? NSNull(),
                ] as [String: Any]
        }
        if let opening { report["opening"] = Self.progress(opening, at: uptime) }
        if let saving { report["save"] = Self.progress(saving, at: uptime) }
        var data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
        if data.count > ActionJournal.snapshotLimit, var rendering = report["rendering"] as? [String: Any],
            var hitches = rendering["recent_hitches"] as? [[String: Any]]
        {
            let total = hitches.count
            while data.count > ActionJournal.snapshotLimit, !hitches.isEmpty {
                hitches.removeLast()
                rendering["recent_hitches"] = hitches
                rendering["recent_hitches_omitted"] = total - hitches.count
                report["rendering"] = rendering
                data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            }
        }
        return data
    }

    private static func progress(_ value: LoadingProgress.Snapshot, at uptime: Double) -> [String: Any] {
        [
            "name": value.name, "outcome": value.outcome?.rawValue as Any? ?? NSNull(), "seconds": value.elapsed(at: uptime),
            "stage": value.step.title, "stage_seconds": value.stageElapsed(at: uptime), "completed": value.step.completed,
            "total": value.step.total as Any? ?? NSNull(),
            "stages": value.stages.map { ["title": $0.title, "seconds": $0.seconds] as [String: Any] },
        ]
    }
}
