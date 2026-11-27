import Assets
import Concurrency
import Document
import Editing
import Foundation
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import Voxel
import WorldFiles
import WorldModel

@MainActor final class DocumentWorkspace {
    let source: DocumentOpening
    let materials: MaterialLibrary
    let renderer: MetalRenderer
    let coordinator: TerrainCoordinator
    let entityShapes = EntityShapeCache()
    let content: DocumentContent
    var document: WorldDocument { content.document }
    private let maps: MapSession
    private let preferences: WorkspacePreferences
    private let issues: IssueLog
    private let dialogs: WindowDialogs
    private let changed: @MainActor () -> Void
    private var connected = false
    private var ready = false
    private let role: DocumentRole
    private var active = true
    private var retirement: Task<Void, Never>?
    private var renderingRetirement: Task<Void, Never>?

    private var editingSession: EditingSession?
    var editing: EditingSession? {
        if case .jigsaw = role { return nil }
        if let editingSession { return editingSession }
        let renderer = renderer
        let editing = EditingSession(
            document: document, structure: source.structure, allowedStates: materials.models?.propertyValues ?? [:], preferences: preferences,
            height: source.height, worldDataVersion: source.worldDataVersion,
            chooseFile: { [dialogs, preferences] request in await WorkspaceFiles.choose(request, using: dialogs, preferences: preferences) },
            cancelFileChoice: { [dialogs] in dialogs.cancel() },
            chooseFirstSaveFile: { [dialogs] in await WorkspaceSave.firstStructureFile(using: dialogs) },
            showPreview: { geometry in try await renderer.prepareEditorPreview(geometry) },
            showIsolation: { packets in try await renderer.prepareEditorIsolation(packets) },
            acceptPreview: { preview, change, erasing in
                await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected, erasing: erasing)
            },
            acceptBounds: { bounds, change, erasing in
                await renderer.commitPreviewBounds(bounds, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { [weak self] change in
            await self?.deliver(change)
        }
        editing.issues = issues
        editing.exportMaterials = materials
        editing.entityShapes = entityShapes
        editingSession = editing
        return editing
    }

    static func open(
        source: DocumentOpening, content: DocumentContent, prepareMaterials: @MainActor () async throws -> MaterialLibrary,
        device: any MTLDevice, openedAt: Double, materialStore: RenderMaterialStore? = nil, setup: WorkPool, cache: TerrainCache?, maps: MapSession,
        preferences: WorkspacePreferences, issues: IssueLog, dialogs: WindowDialogs,
        role: DocumentRole = .document, progress: @MainActor (LoadingStep) -> Void,
        publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void, changed: @escaping @MainActor () -> Void
    ) async throws -> DocumentWorkspace {
        try Task.checkCancellation()
        progress(LoadingStep(title: "Loading textures and models"))
        let materials = try await prepareMaterials()
        try Task.checkCancellation()
        guard !materials.textures.isEmpty else {
            throw WorldError.invalid("No textures are available for the scene. Choose a valid Minecraft client in Resources.")
        }
        _ = try materials.blockCatalog.get()
        progress(LoadingStep(title: "Preparing the view"))
        let mode = issues.mode
        let renderer = try await setup.run {
            try MetalRenderer(device: device, materials: materials, openedAt: openedAt, diagnostics: mode, materialStore: materialStore)
        }
        do {
            try Task.checkCancellation()
            let coordinator = TerrainCoordinator(
                world: source.world, materials: materials, renderer: renderer, cache: cache,
                store: content.store, documentView: await content.document.snapshot(), publish: publish)
            return DocumentWorkspace(
                source: source, content: content, materials: materials, renderer: renderer, coordinator: coordinator,
                maps: maps, preferences: preferences, issues: issues, dialogs: dialogs, role: role, changed: changed)
        } catch {
            await renderer.finish()
            throw error
        }
    }

    private var store: WorldStore { content.store }

    private init(
        source: DocumentOpening, content: DocumentContent, materials: MaterialLibrary, renderer: MetalRenderer, coordinator: TerrainCoordinator,
        maps: MapSession, preferences: WorkspacePreferences, issues: IssueLog, dialogs: WindowDialogs, role: DocumentRole,
        changed: @escaping @MainActor () -> Void
    ) {
        self.source = source
        self.content = content
        self.materials = materials
        self.renderer = renderer
        self.coordinator = coordinator
        self.maps = maps
        self.preferences = preferences
        self.issues = issues
        self.changed = changed
        self.dialogs = dialogs
        self.role = role
    }

    func connect(clipboard: BlockClipboard?) async throws {
        guard active else { throw CancellationError() }
        connected = true
        let document = document
        await entityShapes.connect(materials) { position in
            try await document.column(position.column).flatMap { LivingRootPose.bed(at: position, in: $0) }
        }
        if case .document = role {
            await maps.connect(store: store, materials: materials, height: source.height, document: document, bounds: source.structure?.bounds) {
                [weak self] issue in
                guard let self, self.active else { return }
                self.issues.report(issue.description, code: "map.preparation")
            }
        }
        try Task.checkCancellation()
        guard active else { throw CancellationError() }
        if let editing {
            editing.retainClipboard(clipboard)
            editing.statusModel.saveNotice = source.writeNotice?.saveNotice
            if let bounds = source.structure?.bounds { editing.select(bounds) }
            await editing.refreshStatus()
        }
        ready = true
    }

    private func deliver(_ change: DocumentChange) async {
        guard active else { return }
        await coordinator.invalidate(change)
        guard active else { return }
        if case .document = role { await maps.documentChanged(change) }
        guard active else { return }
        changed()
    }

    func stopAcceptingChanges() {
        active = false
        editingSession?.retire()
    }

    func mapDiagnostics() async throws -> Data { try await maps.diagnostics() }

    func retire(drainRendering: Bool? = nil) -> Task<Void, Never> {
        if let retirement {
            guard drainRendering != false else { return retirement }
            if let renderingRetirement { return renderingRetirement }
            let task = Task {
                await retirement.value
                await editingSession?.finish(drainRendering: drainRendering ?? ready)
                await finishRendering()
            }
            renderingRetirement = task
            return task
        }
        stopAcceptingChanges()
        let mapRetirement = connected ? maps.retire() : nil
        let task = Task {
            await coordinator.stop()
            await mapRetirement?.value
            await editingSession?.finish(drainRendering: drainRendering ?? ready)
            if drainRendering != false { await finishRendering() }
        }
        retirement = task
        if drainRendering != false { renderingRetirement = task }
        return task
    }

    private func finishRendering() async {
        await coordinator.finish(flushCache: false)
        await renderer.finish()
    }
}
