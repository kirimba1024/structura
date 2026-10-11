import Editing
import WorldModel
import Voxel
import Meshing
import MapsCore
import Streaming
import Rendering
import Foundation

struct SmokeReport {
    let report: [String: Any]
    let failures: [String]

    @MainActor static func collect(options: LaunchOptions,renderer: MetalRenderer?,coordinator: TerrainCoordinator?,editing: EditingSession?,editingCheck: Task<[String: Bool],Error>?,cache: TerrainCache?,startCamera: FlightCamera,camera: FlightCamera,error: String?) async -> Self {
        var report: [String: Any] = [:], failures: [String] = []
        if let error { failures.append(error) }
        if let editingCheck {
            do { report["editing_checks"] = try await editingCheck.value }
            catch { failures.append(error.localizedDescription) }
        }
        if let renderer {
            let data = await renderer.report()
            report.merge((try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]) { _,value in value }
        }
        if let coordinator {
            let s = await coordinator.statistics()
            failures.append(contentsOf: s.errors)
            report["complete_radius_ms"] = s.completeRadiusMilliseconds as Any? ?? NSNull()
            report["products"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(s.products))
            report["streaming"] = ["loaded":s.loaded,"requested":s.requested,"missing":s.missing,"active":s.active,"reads":s.readCount,"reuse":s.reuseCount,"mesh_task_wall_ms_sum":s.meshMilliseconds,"store_bytes":s.cpuBytes,"errors":s.errors,"simplified_block_types":s.approximateTypes,"simplified_block_states":s.approximateStates]
        }
        if options.editSmoke, let editing {
            let state = await editing.document.status()
            if (report["document_revision"] as? UInt64 ?? 0) < state.revision || (report["pending_replacements"] as? Int ?? 0) != 0 {
                failures.append("The accepted edit has not reached the rendered scene")
            }
        }
        if let cache { report["terrain_cache"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(await cache.statistics())) }
        report["scope"] = "Native editor: exact terrain, map, draft tools, structures and selection export"
        report["route"] = options.editSmoke ? "selection → preview/cancel → Fill → Undo → Redo → Copy/Move → Undo → Redo; session edits only" : "spawn +\(options.heightOffset ?? 48)Y; pitch \(options.cameraPitch ?? 40); strafe 64 blocks/s at 4–7s; turn at 8–9s"
        if options.stationary && !options.editSmoke { report["route"] = "stationary; spawn +\(options.heightOffset ?? 48)Y; pitch \(options.cameraPitch ?? 40)" }
        report["radius"] = TerrainRange.blocks; report["duration_seconds"] = options.duration
        report["initial_camera"] = ["position": [startCamera.position.x,startCamera.position.y,startCamera.position.z],"yaw": startCamera.yaw,"pitch": startCamera.pitch]
        report["final_camera"] = [camera.position.x,camera.position.y,camera.position.z]
        if (report["terrain_frames"] as? Int ?? 0) == 0 { failures.append("No terrain frame was presented; keep the window visible and display awake") }
        if let failure = report["capture_or_gpu_error"] as? String { failures.append(failure) }
        report["fatal_error"] = failures.isEmpty ? NSNull() : failures.joined(separator: "\n") as Any
        return Self(report: report,failures: failures)
    }
}
