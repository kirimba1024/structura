import Analysis
import Editing
import Foundation
import Maps
import Meshing
import Rendering

enum ExportKind { case structure, model }

struct RecentDocument: Codable, Equatable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case world = "World"
        case structure = "Structure"
        case jigsaw = "Jigsaw"
    }

    let kind: Kind
    var reference: WorkspaceFileReference
    var url: URL { reference.location }

    init(_ url: URL, kind: Kind) {
        self.kind = kind
        reference = WorkspaceFileReference(url.standardizedFileURL)
    }
}

@MainActor final class WorkspacePreferences: EditingPreferences {
    static let keyPrefix = "Structura.preferences.v1."
    private let defaults: UserDefaults?
    private var restoring = true
    let applyMode = EditingApplyMode()

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        sidebarWidth = load("sidebarWidth", fallback: WorkspacePaneSize.initial)
        view = load("view", fallback: ViewOptions())
        resourcePacks = loadFiles("resourcePacks")
        client = loadFile("client")
        map = load("map", fallback: MapSettings())
        preview = load("preview", fallback: PreviewSettings())
        applyMode.immediate = load("applyImmediately", fallback: false)
        let storedRecent = load("recentDocuments", fallback: Optional<[RecentDocument]>.none)
        var recent = storedRecent ?? loadFiles("recentWorlds").map { RecentDocument($0, kind: .world) }
        let previousRecent = recent
        for index in recent.indices { _ = recent[index].reference.resolve() }
        if storedRecent == nil || recent != previousRecent { persist("recentDocuments", recent) }
        recentDocuments = recent
        recentMaterials = load("recentMaterials", fallback: [String]())
        structureCollection = loadFile("structureCollection")
        jigsawRuntime = load("jigsawRuntime", fallback: [String: URL]())
        for kind in [ExportKind.structure, .model] {
            exportFormats[kind] = load(exportKey(kind), fallback: Optional<String>.none)
        }
        restoring = false
        applyMode.changed = { [weak self] in self?.store("applyImmediately", $0) }
    }
    func makeMapSession() -> MapSession {
        MapSession(settings: map, persist: { [weak self] in self?.map = $0 })
    }

    private var sidebarWidthValue = WorkspacePaneSize.initial
    var sidebarWidth: CGFloat {
        get { sidebarWidthValue }
        set {
            let value = WorkspacePaneSize.clamped(newValue)
            guard sidebarWidthValue != value else { return }
            sidebarWidthValue = value
            store("sidebarWidth", value)
        }
    }

    var view = ViewOptions() { didSet { if view != oldValue { store("view", view) } } }
    var resourcePacks: [URL] = [] { didSet { if resourcePacks != oldValue { storeFiles("resourcePacks", resourcePacks) } } }
    var client: URL? { didSet { if client != oldValue { storeFile("client", client) } } }
    var structureCollection: URL? {
        didSet { if structureCollection != oldValue { storeFile("structureCollection", structureCollection) } }
    }
    var jigsawRuntime: [String: URL] = [:] { didSet { if jigsawRuntime != oldValue { store("jigsawRuntime", jigsawRuntime) } } }
    var collectionNotesDirectory: URL? {
        defaults == nil ? nil : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Structura/Collections")
    }
    private var mapValue = MapSettings()
    private var previewValue = PreviewSettings()
    private(set) var recentDocuments: [RecentDocument] = [] {
        didSet { if recentDocuments != oldValue { store("recentDocuments", recentDocuments) } }
    }
    private var materials: [String] = []
    private var exportFormats: [ExportKind: String] = [:]

    var map: MapSettings {
        get { mapValue }
        set {
            var value = newValue
            if !value.radius.isFinite || !((value.radius * 2 + 1) * 16).isFinite { value.radius = 8 }
            value.radius = max(-0.375, value.radius)
            if value.mode == .auto { value.mode = .cave }
            if value.projection == .bottom || value.mode != .slice && value.mode != .projection { value.projection = .top }
            mapValue = value
            store("map", value)
        }
    }

    var preview: PreviewSettings {
        get { previewValue }
        set {
            previewValue = newValue
            previewValue.layers.formIntersection([.envelope, .aura, .cavern, .ground])
            store("preview", previewValue)
        }
    }

    var recentWorlds: [String] {
        get { recentDocuments.filter { $0.kind == .world }.prefix(8).map { $0.url.path } }
        set {
            var worlds = newValue.prefix(8).map { path in
                recentDocuments.first { $0.kind == .world && $0.url.path == path } ?? RecentDocument(URL(fileURLWithPath: path), kind: .world)
            }.makeIterator()
            let updated = recentDocuments.compactMap { $0.kind == .world ? worlds.next() : $0 }
            recentDocuments = Array((updated + Array(worlds)).prefix(16))
        }
    }

    func rememberOpened(_ url: URL, kind: RecentDocument.Kind, replacing previous: URL? = nil) {
        let entry = RecentDocument(url, kind: kind)
        let replacedPath = previous?.standardizedFileURL.path
        let existing = recentDocuments.filter {
            $0.kind != kind || $0.url.path != entry.url.path && $0.url.path != replacedPath
        }
        recentDocuments = Array(([entry] + existing).prefix(16))
    }

    var recentMaterials: [String] {
        get { materials }
        set {
            materials = Array(newValue.prefix(12))
            store("recentMaterials", materials)
        }
    }

    func exportFormat(_ kind: ExportKind) -> String? { exportFormats[kind] }
    func rememberExport(_ format: String, kind: ExportKind) {
        exportFormats[kind] = format
        store(exportKey(kind), format)
    }

    private func exportKey(_ kind: ExportKind) -> String { kind == .structure ? "exportStructure" : "exportModel" }

    private func loadFile(_ key: String) -> URL? {
        guard var reference = load(key, fallback: Optional<WorkspaceFileReference>.none) else { return nil }
        let previous = reference
        let url = reference.resolve()
        if reference != previous { persist(key, reference) }
        return url
    }

    private func storeFile(_ key: String, _ url: URL?) {
        guard !restoring, defaults != nil else { return }
        if !persist(key, url.map(WorkspaceFileReference.init)) { persist(key, url) }
    }

    private func storeFiles(_ key: String, _ urls: [URL]) {
        guard !restoring, defaults != nil else { return }
        if !persist(key, urls.map(WorkspaceFileReference.init)) { persist(key, urls) }
    }

    private func loadFiles(_ key: String) -> [URL] {
        var references = load(key, fallback: [WorkspaceFileReference]())
        let previous = references
        let urls = references.indices.map { references[$0].resolve() }
        if references != previous { persist(key, references) }
        return urls
    }

    private func load<Value: Decodable>(_ key: String, fallback: Value) -> Value {
        guard let data = defaults?.data(forKey: Self.keyPrefix + key), data.count <= 64 << 10 else { return fallback }
        return (try? JSONDecoder().decode(Value.self, from: data)) ?? fallback
    }

    private func store<Value: Encodable>(_ key: String, _ value: Value) {
        guard !restoring else { return }
        persist(key, value)
    }

    @discardableResult private func persist<Value: Encodable>(_ key: String, _ value: Value) -> Bool {
        guard let defaults, let data = try? JSONEncoder().encode(value), data.count <= 64 << 10 else { return false }
        defaults.set(data, forKey: Self.keyPrefix + key)
        return true
    }
}
