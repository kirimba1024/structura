import Editing
import Maps
import Voxel
import Meshing
import MapsCore
import Assets
import Document
import WorldFiles
import Streaming
import Rendering
import Concurrency
import WorldModel
import Foundation
import Metal

@MainActor final class DocumentWorkspace {
    let source: DocumentOpening
    let materials: MaterialLibrary
    let renderer: MetalRenderer
    let coordinator: TerrainCoordinator
    let entityShapes = EntityShapeCache()
    let document: WorldDocument
    private let maps: MapSession
    private let preferences: WorkspacePreferences
    private let issues: IssueLog
    private let dialogs: WindowDialogs
    private let changed: @MainActor () -> Void
    private var connected = false
    private var ready = false
    private var active = true
    private var retirement: Task<Void,Never>?

    private var editingSession: EditingSession?
    var editing: EditingSession {
        if let editingSession { return editingSession }
        let renderer = renderer
        let editing = EditingSession(document: document,structure: source.structure,allowedStates: materials.models?.propertyValues ?? [:],preferences: preferences,height: source.height,worldDataVersion: source.worldDataVersion,dialogs: dialogs,
            showPreview: { geometry,_ in try await renderer.preparePreview(geometry) }) { [weak self] change in
                await self?.deliver(change)
            }
        editing.issues = issues
        editing.exportMaterials = materials
        editing.entityShapes = entityShapes
        editingSession = editing
        return editing
    }

    static func open(input: URL,structure: StructureSource? = nil,region: String?,paletteIndex: Int,assets: URL?,packs: [URL],preparedMaterials: MaterialLibrary?,
                     device: any MTLDevice,openedAt: Double,setup: WorkPool,cache: TerrainCache?,maps: MapSession,preferences: WorkspacePreferences,issues: IssueLog,dialogs: WindowDialogs,
                     loading: LoadingProgress,progress: @MainActor (LoadingStep) -> Void,
                     publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void,changed: @escaping @MainActor () -> Void) async throws -> DocumentWorkspace {
        let input = try await setup.run { try DocumentOpening.storage(input) }
        let source = try await setup.run { try DocumentOpening(input,region: region,paletteIndex: paletteIndex,structure: structure) }
        try Task.checkCancellation()
        progress(LoadingStep(title: "Loading textures and models"))
        let materials: MaterialLibrary
        if let preparedMaterials { materials = preparedMaterials }
        else if let assets {
            materials = try await setup.runCancellable { check in
                try MaterialLibrary.load(from: assets,packs: packs) { step in try check(); loading.update(step) }
            }
        } else { throw WorldError.invalid(MinecraftClient.missing) }
        try Task.checkCancellation()
        progress(LoadingStep(title: "Preparing the view"))
        let mode = issues.mode
        let renderer = try await setup.run { try MetalRenderer(device: device,materials: materials,openedAt: openedAt,diagnostics: mode) }
        do {
            try Task.checkCancellation()
            let world = source.world
            let store = WorldStore(world: world,structure: source.structure)
            let persistence = source.structure.map(DocumentPersistence.structure) ?? .world(world)
            let document = WorldDocument(world: world,bounds: source.structure?.bounds,persistence: persistence,
                sourcesChanged: { await store.refresh($0,affected: $1) }) { try await store.documentSource($0) }
            try Task.checkCancellation()
            let coordinator = TerrainCoordinator(world: world,materials: materials,renderer: renderer,cache: cache,store: store,documentView: await document.snapshot(),publish: publish)
            return DocumentWorkspace(source: source,materials: materials,renderer: renderer,coordinator: coordinator,document: document,
                                     store: store,maps: maps,preferences: preferences,issues: issues,dialogs: dialogs,changed: changed)
        } catch {
            await renderer.finish()
            throw error
        }
    }

    private let store: WorldStore

    private init(source: DocumentOpening,materials: MaterialLibrary,renderer: MetalRenderer,coordinator: TerrainCoordinator,document: WorldDocument,
                 store: WorldStore,maps: MapSession,preferences: WorkspacePreferences,issues: IssueLog,dialogs: WindowDialogs,changed: @escaping @MainActor () -> Void) {
        self.source = source; self.materials = materials; self.renderer = renderer; self.coordinator = coordinator; self.document = document
        self.store = store; self.maps = maps; self.preferences = preferences; self.issues = issues; self.changed = changed
        self.dialogs = dialogs
    }

    func connect(clipboard: BlockClipboard?) async throws {
        guard active else { throw CancellationError() }
        connected = true
        await entityShapes.connect(materials)
        await maps.connect(store: store,materials: materials,height: source.height,document: document,bounds: source.structure?.bounds)
        try Task.checkCancellation()
        guard active else { throw CancellationError() }
        editing.retainClipboard(clipboard)
        if let bounds = source.structure?.bounds { editing.select(bounds) }
        ready = true
        await editing.refreshStatus()
    }

    private func deliver(_ change: DocumentChange) async {
        guard active else { return }
        if let preview = editingSession?.presentedPreview?.render {
            await renderer.commitPreview(preview,revision: change.revision,addresses: change.affected)
        }
        await coordinator.invalidate(change)
        guard active else { return }
        await maps.documentChanged(change)
        guard active else { return }
        changed()
    }

    func stopAcceptingChanges() {
        active = false
        editingSession?.retire()
    }

    func mapDiagnostics() async throws -> Data { try await maps.diagnostics() }

    func retire() -> Task<Void,Never> {
        if let retirement { return retirement }
        stopAcceptingChanges()
        let mapRetirement = connected ? maps.retire() : nil
        let task = Task {
            await coordinator.stop()
            await mapRetirement?.value
            await editingSession?.finish(drainRendering: ready)
            await coordinator.finish(flushCache: false)
            await renderer.finish()
        }
        retirement = task
        return task
    }
}
