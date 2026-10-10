import Foundation

@MainActor final class WorkspacePreferences {
    struct MapSettings {
        var radius = 8.0
        var projection = MapProjection.top
        var mode = MapMode.surface
        var creatures = CreatureMarkers.auto
        var colors = MapColorStyle()
        var grid = false
    }

    struct PreviewSettings {
        var shown = true
        var mode = SelectionViewMode.sides
        var layers = ProjectionLayers.ground
        var coloring = ProjectionColoring.families
    }

    enum ExportKind: String { case structure = "structureFormat",model = "modelFormat" }

    private let defaults: UserDefaults?
    private var memory: [String: Any] = [:]
    init(defaults: UserDefaults? = nil) { self.defaults = defaults }

    var view: ViewOptions {
        get {
            ViewOptions(faceShading: bool("faceShading",fallback: true),ambientOcclusion: bool("ambientOcclusion",fallback: true),
                        animatedTextures: bool("animatedTextures",fallback: true),fluidFog: bool("fluidFog",fallback: true),showsCreatures: bool("showsCreatures",fallback: true),
                        chunkColumns: bool("chunkColumns",fallback: false),sectionGrid: bool("sectionGrid",fallback: false))
        }
        set {
            store(newValue.faceShading,forKey: "faceShading")
            store(newValue.ambientOcclusion,forKey: "ambientOcclusion")
            store(newValue.animatedTextures,forKey: "animatedTextures")
            store(newValue.fluidFog,forKey: "fluidFog")
            store(newValue.showsCreatures,forKey: "showsCreatures")
            store(newValue.chunkColumns,forKey: "chunkColumns")
            store(newValue.sectionGrid,forKey: "sectionGrid")
        }
    }

    var map: MapSettings {
        get {
            var value = MapSettings()
            if let radius = self.value("mapRadius") as? Double,radius.isFinite,((radius*2+1)*16).isFinite {
                value.radius = max(-0.375,radius)
            }
            value.mode = MapMode(rawValue: string("mapMode") ?? "") ?? .surface
            if value.mode == .auto { value.mode = .cave }
            value.projection = MapProjection(rawValue: string("mapProjection") ?? "") ?? .top
            if value.projection == .bottom || value.mode != .slice && value.mode != .projection { value.projection = .top }
            value.creatures = CreatureMarkers(rawValue: string("mapCreatures") ?? "") ?? .auto
            value.colors = MapColorStyle(coloring: MapColoring(rawValue: string("mapColoring") ?? "") ?? .material,
                                        contours: bool("mapContours",fallback: false))
            value.grid = bool("mapGrid",fallback: false)
            return value
        }
        set {
            store(newValue.radius,forKey: "mapRadius")
            store(newValue.projection.rawValue,forKey: "mapProjection")
            store(newValue.mode.rawValue,forKey: "mapMode")
            store(newValue.creatures.rawValue,forKey: "mapCreatures")
            store(newValue.colors.coloring.rawValue,forKey: "mapColoring")
            store(newValue.colors.contours,forKey: "mapContours")
            store(newValue.grid,forKey: "mapGrid")
        }
    }

    var preview: PreviewSettings {
        get {
            let layers = value("selectionPreviewLayers") as? Int ?? ProjectionLayers.ground.rawValue
            return PreviewSettings(shown: bool("projectionsShown",fallback: true),
                mode: SelectionViewMode(rawValue: string("selectionPreviewMode") ?? "") ?? .sides,
                layers: ProjectionLayers(rawValue: layers).intersection([.envelope,.aura,.cavern,.ground]),
                coloring: ProjectionColoring(rawValue: string("selectionPreviewColoring") ?? "") ?? .families)
        }
        set {
            store(newValue.shown,forKey: "projectionsShown")
            store(newValue.mode.rawValue,forKey: "selectionPreviewMode")
            store(newValue.layers.rawValue,forKey: "selectionPreviewLayers")
            store(newValue.coloring.rawValue,forKey: "selectionPreviewColoring")
        }
    }

    var resourcePacks: [URL] {
        get { strings("resourcePacks").map { URL(fileURLWithPath: $0) } }
        set { store(newValue.map(\.path),forKey: "resourcePacks") }
    }

    var client: URL? {
        get { (value("minecraftClient") as? String).map { URL(fileURLWithPath: $0) } }
        set { store(newValue?.path,forKey: "minecraftClient") }
    }

    var recentWorlds: [String] {
        get { strings("recentWorlds") }
        set { store(Array(newValue.prefix(8)),forKey: "recentWorlds") }
    }

    var recentMaterials: [String] {
        get { strings("recentMaterials") }
        set { store(Array(newValue.prefix(12)),forKey: "recentMaterials") }
    }

    func exportFormat(_ kind: ExportKind) -> String? { string(kind.rawValue) }
    func rememberExport(_ format: String,kind: ExportKind) { store(format,forKey: kind.rawValue) }

    private func value(_ key: String) -> Any? { memory[key] ?? defaults?.object(forKey: key) }
    private func string(_ key: String) -> String? { value(key) as? String }
    private func store(_ value: Any?,forKey key: String) { memory[key] = value; defaults?.set(value,forKey: key) }

    private func bool(_ key: String,fallback: Bool) -> Bool { value(key) as? Bool ?? fallback }
    private func strings(_ key: String) -> [String] { value(key) as? [String] ?? [] }
}
