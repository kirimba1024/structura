import Document
import Maps
import Analysis
import Meshing
import MapsCore
import Rendering
import Foundation

@MainActor final class WorkspacePreferences {




    func makeMapSession() -> MapSession {
        MapSession(settings: map, persist: { [weak self] in self?.map = $0 })
    }

    func makeProjectionSession(document: WorldDocument) -> ProjectionSession {
        ProjectionSession(document: document, settings: preview, persist: { [weak self] in self?.preview = $0 })
    }

    enum ExportKind { case structure,model }

    var view = ViewOptions()
    var resourcePacks: [URL] = []
    var client: URL?
    private var mapValue = MapSettings()
    private var previewValue = PreviewSettings()
    private var worlds: [String] = []
    private var materials: [String] = []
    private var exportFormats: [ExportKind: String] = [:]

    var map: MapSettings {
        get { mapValue }
        set {
            var value = newValue
            if !value.radius.isFinite || !((value.radius*2+1)*16).isFinite { value.radius = 8 }
            value.radius = max(-0.375,value.radius)
            if value.mode == .auto { value.mode = .cave }
            if value.projection == .bottom || value.mode != .slice && value.mode != .projection { value.projection = .top }
            mapValue = value
        }
    }

    var preview: PreviewSettings {
        get { previewValue }
        set {
            previewValue = newValue
            previewValue.layers.formIntersection([.envelope,.aura,.cavern,.ground])
        }
    }

    var recentWorlds: [String] {
        get { worlds }
        set { worlds = Array(newValue.prefix(8)) }
    }

    var recentMaterials: [String] {
        get { materials }
        set { materials = Array(newValue.prefix(12)) }
    }

    func exportFormat(_ kind: ExportKind) -> String? { exportFormats[kind] }
    func rememberExport(_ format: String,kind: ExportKind) { exportFormats[kind] = format }
}
