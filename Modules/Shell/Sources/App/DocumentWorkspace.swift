import Assets
import Concurrency
import Diagnostics
import Document
import Editing
import Foundation
import Maps
import MapsCore
import Meshing
import Metal
import Observation
import Rendering
import Streaming
import Voxel
import WorldFiles
import WorldModel

@Observable @MainActor final class DocumentWorkspace {
    let source: DocumentOpening
    private(set) var materials: MaterialLibrary
    private(set) var renderer: MetalRenderer
    private(set) var coordinator: TerrainCoordinator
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
        let editing = EditingSession(
            document: document, structure: source.structure, allowedStates: materials.models?.propertyValues ?? [:], preferences: preferences,
            height: source.height, worldDataVersion: source.worldDataVersion,
            terrainCachedColumns: { [store] addresses in await store.cachedColumns(addresses, requiringEntities: true) },
            terrainScope: source.structure?.clipboard.anchorScope ?? .structureIn(source.dimensionID),
            chooseFile: { [dialogs, preferences] request in await WorkspaceFiles.choose(request, using: dialogs, preferences: preferences) },
            cancelFileChoice: { [dialogs] in dialogs.cancel() },
            chooseFirstSaveFile: { [dialogs] in await WorkspaceSave.firstStructureFile(using: dialogs) },
            showPreview: { [weak self] geometry in
                guard let renderer = await self?.renderer else { return nil }
                return try await renderer.prepareEditorPreview(geometry)
            },
            showIsolation: { [weak self] packets in
                guard let renderer = await self?.renderer else { return nil }
                return try await renderer.prepareEditorIsolation(packets)
            },
            acceptPreview: { [weak self] preview, change, erasing in
                guard let renderer = await self?.renderer else { return }
                await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected, erasing: erasing)
            },
            acceptBounds: { [weak self] bounds, change, erasing in
                guard let renderer = await self?.renderer else { return }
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
        publish: @escaping @MainActor @Sendable (UUID, StreamingStatus) -> Void, changed: @escaping @MainActor () -> Void
    ) async throws -> DocumentWorkspace {
        try Task.checkCancellation()
        progress(LoadingStep(title: "Loading textures and models"))
        let materials = try await prepareMaterials()
        let materialID = materials.identity
        let rendering = try await prepareRendering(
            source: source, content: content, role: role, materials: materials, device: device, openedAt: openedAt,
            materialStore: materialStore, setup: setup, cache: cache, diagnostics: issues.mode, progress: progress,
            publish: { update in publish(materialID, update) })
        return DocumentWorkspace(
            source: source, content: content, materials: materials, renderer: rendering.renderer, coordinator: rendering.coordinator,
            maps: maps, preferences: preferences, issues: issues, dialogs: dialogs, role: role, changed: changed)
    }

    struct RenderingResources {
        let materials: MaterialLibrary
        let renderer: MetalRenderer
        let coordinator: TerrainCoordinator
        let revision: UInt64
        func finish() async {
            await coordinator.finish(flushCache: false)
            await renderer.finish()
        }
    }

    private static func prepareRendering(
        source: DocumentOpening, content: DocumentContent, role: DocumentRole, materials: MaterialLibrary, device: any MTLDevice,
        openedAt: Double, materialStore: RenderMaterialStore?, setup: WorkPool, cache: TerrainCache?, diagnostics: DiagnosticMode,
        progress: @MainActor (LoadingStep) -> Void, publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void
    ) async throws -> RenderingResources {
        try Task.checkCancellation()
        guard !materials.textures.isEmpty else {
            throw WorldError.invalid("No textures are available for the scene. Choose a valid Minecraft client in Resources.")
        }
        _ = try materials.blockCatalog.get()
        progress(LoadingStep(title: "Preparing the view"))
        let usesIsolatedTerrain = if case .isolate = role { true } else { false }
        let renderer = try await setup.run {
            try MetalRenderer(
                device: device, materials: materials, openedAt: openedAt, diagnostics: diagnostics, materialStore: materialStore,
                showsAcceptedChangeBounds: !usesIsolatedTerrain, usesIsolatedTerrain: usesIsolatedTerrain)
        }
        do {
            try Task.checkCancellation()
            let view = await content.document.snapshot()
            let coordinator = TerrainCoordinator(
                world: source.world, materials: materials, renderer: renderer, cache: cache,
                store: content.store, documentView: view, publish: publish)
            return RenderingResources(materials: materials, renderer: renderer, coordinator: coordinator, revision: view.revision)
        } catch {
            await renderer.finish()
            throw error
        }
    }

    func prepareResources(
        _ materials: MaterialLibrary, device: any MTLDevice, openedAt: Double, materialStore: RenderMaterialStore, setup: WorkPool,
        cache: TerrainCache?, progress: @MainActor (LoadingStep) -> Void, publish: @escaping @MainActor @Sendable (StreamingStatus) -> Void
    ) async throws -> RenderingResources {
        guard active else { throw CancellationError() }
        return try await Self.prepareRendering(
            source: source, content: content, role: role, materials: materials, device: device, openedAt: openedAt,
            materialStore: materialStore, setup: setup, cache: cache, diagnostics: issues.mode, progress: progress, publish: publish)
    }

    func acceptsResources(_ resources: RenderingResources) async -> Bool {
        guard active else { return false }
        let revision = await document.revision
        return active && revision == resources.revision
    }

    func installResources(_ resources: RenderingResources) async {
        guard active else {
            await resources.finish()
            return
        }
        let previous = RenderingResources(materials: materials, renderer: renderer, coordinator: coordinator, revision: resources.revision)
        await coordinator.stop()
        guard active else {
            await resources.finish()
            return
        }
        materials = resources.materials
        renderer = resources.renderer
        coordinator = resources.coordinator
        await entityShapes.connect(materials) { [document] position in
            try await document.column(position.column).flatMap { LivingRootPose.bed(at: position, in: $0) }
        }
        if case .document = role {
            await maps.connect(
                store: store, materials: materials, height: source.height, document: document, bounds: editing?.documentBounds,
                preservingView: true, reportIssue: { [weak self] issue in self?.issues.report(issue.description, code: "map.preparation") })
        }
        editing?.updateResources(materials)
        await previous.finish()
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
