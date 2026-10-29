import Editing
import Maps
import Analysis
import Meshing
import Rendering
import Foundation

enum ExportKind { case structure, model }

@MainActor final class WorkspacePreferences: EditingPreferences {
    static let keyPrefix = "Structura.preferences.v1."
    private let defaults: UserDefaults?
    private var restoring = true

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        view = load("view",fallback: ViewOptions())
        resourcePacks = load("resourcePacks",fallback: [URL]())
        client = load("client",fallback: Optional<URL>.none)
        map = load("map",fallback: MapSettings())
        preview = load("preview",fallback: PreviewSettings())
        recentWorlds = load("recentWorlds",fallback: [String]())
        recentMaterials = load("recentMaterials",fallback: [String]())
        structureCollection = load("structureCollection",fallback: Optional<URL>.none)
        for kind in [ExportKind.structure,.model] {
            exportFormats[kind] = load(exportKey(kind),fallback: Optional<String>.none)
        }
        restoring = false
    }
    func makeMapSession() -> MapSession {
        MapSession(settings: map, persist: { [weak self] in self?.map = $0 })
    }

    var view = ViewOptions() { didSet { if view != oldValue { store("view",view) } } }
    var resourcePacks: [URL] = [] { didSet { if resourcePacks != oldValue { store("resourcePacks",resourcePacks) } } }
    var client: URL? { didSet { if client != oldValue { store("client",client) } } }
    var structureCollection: URL? { didSet { if structureCollection != oldValue { store("structureCollection",structureCollection) } } }
    var collectionNotesDirectory: URL? {
        defaults == nil ? nil : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Structura/Collections")
    }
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
            store("map",value)
        }
    }

    var preview: PreviewSettings {
        get { previewValue }
        set {
            previewValue = newValue
            previewValue.layers.formIntersection([.envelope,.aura,.cavern,.ground])
            store("preview",previewValue)
        }
    }

    var recentWorlds: [String] {
        get { worlds }
        set { worlds = Array(newValue.prefix(8)); store("recentWorlds",worlds) }
    }

    var recentMaterials: [String] {
        get { materials }
        set { materials = Array(newValue.prefix(12)); store("recentMaterials",materials) }
    }

    func exportFormat(_ kind: ExportKind) -> String? { exportFormats[kind] }
    func rememberExport(_ format: String,kind: ExportKind) { exportFormats[kind] = format; store(exportKey(kind),format) }

    private func exportKey(_ kind: ExportKind) -> String { kind == .structure ? "exportStructure" : "exportModel" }

    private func load<Value: Decodable>(_ key: String,fallback: Value) -> Value {
        guard let data = defaults?.data(forKey: Self.keyPrefix+key),data.count <= 64 << 10 else { return fallback }
        return (try? JSONDecoder().decode(Value.self,from: data)) ?? fallback
    }

    private func store<Value: Encodable>(_ key: String,_ value: Value) {
        guard !restoring,let defaults,let data = try? JSONEncoder().encode(value),data.count <= 64 << 10 else { return }
        defaults.set(data,forKey: Self.keyPrefix+key)
    }
}
