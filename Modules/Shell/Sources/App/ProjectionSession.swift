import Analysis
import Voxel
import Meshing
import MapsCore
import Formats
import Assets
import Document
import Concurrency
import WorldModel
import CoreGraphics
import Foundation

enum SelectionViewMode: String, CaseIterable, Sendable {
    case model = "3D"
    case sides = "Six sides"
}

@MainActor final class ProjectionSession: ObservableObject {
    private struct ContentKey: Equatable {
        let request: Request
        let dependencies: DocumentDependencies
        let materials: Data?
        var virtualRevision = 0
        var layers: ProjectionLayers = []
        var coloring: ProjectionColoring = .blocks
    }
    private struct SheetEntry {
        let key: ContentKey
        let sheet: ProjectionSheet
        let images: [CGImage]
        var bytes: Int { sheet.views.reduce(0) { $0 + $1.pixels.count * 2 + $1.depths.count * 4 } }
    }
    typealias Request = SelectionRequest

    @Published var shown: Bool {
        didSet {
            storeSettings()
            if shown != oldValue { refresh() }
        }
    }
    @Published var mode: SelectionViewMode {
        didSet {
            storeSettings()
            if mode != oldValue { refresh() }
        }
    }
    @Published var layers: ProjectionLayers {
        didSet {
            storeSettings()
            if layers != oldValue { refresh() }
        }
    }
    @Published var coloring: ProjectionColoring {
        didSet {
            storeSettings()
            if coloring != oldValue { refresh() }
        }
    }
    @Published private(set) var sheet: ProjectionSheet?
    @Published private(set) var images: [CGImage] = []
    @Published private(set) var model: SelectionModel?
    @Published private(set) var modelRevision = 0
    @Published private(set) var status = "Select an area to see it from six sides."

    func modelFailed(_ error: Error,revision: Int) {
        guard modelRevision == revision else { return }
        status = "Unable to display the selection model: "+error.localizedDescription
    }

    @Published private(set) var running = false
    var materials: MaterialLibrary? { didSet { refresh() } }
    var orbit = ModelOrbit()
    @Published var rotationPaused = false
    private let document: WorldDocument
    private let preferences: WorkspacePreferences
    private let pool = WorkPool(name: "Selection projections", count: 1)
    private var request: Request?
    private var virtualValue: BlockClipboard?
    private var standaloneEntity: WorldEntity?
    private var virtualRevision = 0
    private var view = DocumentView()
    private let work = LatestTask()
    private var modelKey: ContentKey?
    private var captured: (request: Request, content: CapturedSelection)?
    private var sheets: [SheetEntry] = []
    var isSingleBlock: Bool { !isEntity && request?.selection.volume == 1 }
    var isEntity: Bool { request?.entity != nil || virtualValue.map(\.isEntityOnly) == true }

    init(document: WorldDocument, preferences: WorkspacePreferences = WorkspacePreferences()) {
        self.document = document
        self.preferences = preferences
        let settings = preferences.preview
        shown = settings.shown
        mode = settings.mode
        layers = settings.layers
        coloring = settings.coloring
    }

    private func storeSettings() {
        preferences.preview = .init(shown: shown, mode: mode, layers: layers, coloring: coloring)
    }

    func update(_ request: Request?) {
        guard request != self.request || virtualValue != nil || standaloneEntity != nil else { return }
        virtualValue = nil
        standaloneEntity = nil
        if request != self.request {
            sheet = nil; images = []
            if model != nil { publish(model: nil) }
            modelKey = nil
        }
        self.request = request
        refresh()
    }

    func showVirtual(_ value: BlockClipboard) {
        standaloneEntity = nil
        virtualRevision += 1
        virtualValue = value
        request = Request(selection: value.selection(at: BlockPosition.zero))
        modelKey = nil; captured = nil; sheets = []
        sheet = nil; images = []
        if model != nil { publish(model: nil) }
        shown = true
        refresh()
    }

    func showEntity(_ entity: WorldEntity) {
        guard standaloneEntity != entity,let point = try? EntityTree.block(entity.data) else { return }
        virtualRevision += 1
        standaloneEntity = entity; virtualValue = nil
        request = Request(selection: BlockSelection(point,point),entity: entity)
        modelKey = nil; captured = nil; sheets = []; sheet = nil; images = []
        if model != nil { publish(model: nil) }
        shown = true
        refresh()
    }

    func documentChanged(_ view: DocumentView) {
        guard view.revision >= self.view.revision else { return }
        let changed =
            request.map { self.view.dependencies(in: $0.selection) != view.dependencies(in: $0.selection) } ?? false
        self.view = view
        if changed,virtualValue == nil { refresh() }
    }

    func waitUntilIdle() async { await work.wait() }

    func cancel() {
        work.cancel()
        running = false
    }

    private func publish(model value: SelectionModel?) {
        model = value
        modelRevision += 1
    }

    private func refresh() {
        work.cancel()
        guard let request else {
            running = false
            sheet = nil
            images = []
            if model != nil { publish(model: nil) }
            modelKey = nil
            captured = nil
            sheets = []
            status = "Select an area to see it."
            return
        }
        guard shown else {
            running = false
            return
        }
        let dependencies = view.dependencies(in: request.selection)
        let baseKey = ContentKey(request: request, dependencies: dependencies, materials: materials?.fingerprint,virtualRevision: virtualRevision)
        let key =
            mode != .sides
            ? baseKey
            : ContentKey(
                request: request, dependencies: dependencies, materials: materials?.fingerprint,virtualRevision: virtualRevision, layers: layers,
                coloring: coloring)
        if mode == .sides, let index = sheets.firstIndex(where: { $0.key == key }) {
            let ready = sheets.remove(at: index)
            sheets.append(ready)
            sheet = ready.sheet
            images = ready.images
            running = false
            status = Self.summary(ready.sheet)
            return
        }
        if mode != .sides, key == modelKey, let model {
            running = false
            status = Self.summary(model)
            return
        }
        let limit = mode != .sides ? SelectionModel.cellLimit : SelectionProjections.cellLimit
        guard request.selection.volume <= limit else {
            running = false
            sheet = nil
            images = []
            if model != nil { publish(model: nil) }
            status =
                "This view shows up to \(limit.formatted()) blocks; the selection has \(request.selection.volume.formatted())."
            return
        }
        let document = document
        let pool = pool
        let layers = layers
        let coloring = coloring
        let materials = materials
        let mode = mode
        let virtualValue = virtualValue
        let entityOnly = isEntity
        let standaloneEntity = standaloneEntity
        status = "Updating selection…"
        running = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { running = false } }
            do {
                try Task.checkCancellation()
                if let standaloneEntity {
                    guard let materials else { throw WorldError.invalid("Entity textures are still loading") }
                    let mesh = try await pool.runCancellable { check in try SurfaceMesh.build(entity: EntityTransform.aligned(standaloneEntity),materials: materials,check: check) }
                    guard work.accepts(ticket) else { return }
                    if mode != .sides {
                        let built = try await pool.runCancellable { check in try SelectionModel.build(mesh,materials: materials,check: check) }
                        guard work.accepts(ticket) else { return }
                        publish(model: built); modelKey = key; status = Self.summary(built)
                    } else {
                        let sheet = try await pool.runCancellable { check in try EntityProjections.render(mesh,origin: request.selection.lower,materials: materials,check: check) }
                        guard work.accepts(ticket) else { return }
                        self.sheet = sheet; images = sheet.views.compactMap(Self.image)
                        remember(sheet,key: key); status = Self.summary(sheet)
                    }
                    return
                }
                let content: CapturedSelection
                if let virtualValue {
                    content = CapturedSelection(revision: 0,value: virtualValue,dependencies: dependencies)
                } else if let captured, captured.request == request, captured.content.dependencies == key.dependencies,
                    await document.matches(captured.content.dependencies, in: request.selection)
                {
                    content = captured.content
                } else {
                    content = try await document.readSelection(request)
                    guard work.accepts(ticket) else { return }
                    captured = (request, content)
                }
                guard work.accepts(ticket) else { return }
                let readyKey = ContentKey(
                    request: request, dependencies: content.dependencies, materials: key.materials,virtualRevision: key.virtualRevision, layers: key.layers,
                    coloring: key.coloring)
                let value = virtualValue == nil && request.entity == nil && request.selection.volume == 1 ? content.value.withoutEntities : content.value
                if mode != .sides {
                    guard let materials else { return }
                    let built = try await pool.runCancellable { check in
                        try SelectionModel.build(entityOnly ? try EntityTransform.aligned(value) : value, materials: materials, check: check)
                    }
                    let current = virtualValue != nil ? true : await document.matches(content.dependencies,in: request.selection)
                    guard current, work.accepts(ticket)
                    else { return }
                    publish(model: built)
                    modelKey = readyKey
                    status = Self.summary(built)
                    return
                }
                let sheet = try await pool.runCancellable { check in
                    if entityOnly {
                        guard let materials else { throw WorldError.invalid("Entity textures are still loading") }
                        return try EntityProjections.render(value,origin: request.selection.lower,materials: materials,check: check)
                    }
                    return try SelectionProjections.render(value, origin: request.selection.lower, materials: materials, coloring: coloring,
                        layers: layers, check: check)
                }
                let current = virtualValue != nil ? true : await document.matches(content.dependencies,in: request.selection)
                guard current, work.accepts(ticket) else {
                    return
                }
                self.sheet = sheet
                images = sheet.views.compactMap(Self.image)
                remember(sheet,key: readyKey)
                status = Self.summary(sheet)
            } catch is CancellationError {
            } catch {
                guard work.accepts(ticket) else { return }
                sheet = nil
                images = []
                if request.entity != nil { publish(model: nil); modelKey = nil }
                status = error.localizedDescription
            }
        }
    }

    private func remember(_ sheet: ProjectionSheet,key: ContentKey) {
        sheets.append(SheetEntry(key: key,sheet: sheet,images: images))
        while sheets.count > 4 || sheets.count > 1 && sheets.reduce(0, { $0+$1.bytes }) > 32 << 20 { sheets.removeFirst() }
    }

    private static func summary(_ sheet: ProjectionSheet) -> String {
        var parts: [String] = []
        if let radius = sheet.cavernRadius { parts.append("Cavern radius \(radius.formatted())") }
        if let ground = sheet.groundY { parts.append("ground Y \(ground)") }
        return parts.joined(separator: " · ")
    }

    private static func summary(_ model: SelectionModel) -> String {
        model.faces == 0
            ? "The selection has no visible blocks."
            : "\(model.faces.formatted()) faces · scroll to zoom, hold to pause, drag to turn"
    }

    private static func image(_ view: ProjectionView) -> CGImage? {
        PixelImage.rgba(Data(view.pixels), width: view.pixelWidth, height: view.pixelHeight)
    }
}
