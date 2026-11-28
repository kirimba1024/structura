import Analysis
import AppKit
import Assets
import Atlas
import Concurrency
import Darwin
import DataEditing
import DataUI
import Document
import Editing
import FileIO
import Formats
import Inspection
import Jigsaw
import Maps
import MapsCore
import Meshing
import Metal
import Observation
import PixelUI
import QuartzCore
import Rendering
import Streaming
import SwiftUI
import UniformTypeIdentifiers
import Voxel
import WorldFiles
import WorldModel
import simd

enum ClipMode: String, CaseIterable, Sendable {
    case off = "All"
    case cut = "Cut"
    case layer = "Layer"
}

enum DocumentRole: Sendable {
    struct JigsawContext: Sendable {
        let projectID: UUID
        let revision: UInt64
        let origin: BlockPosition
        let connections: [JigsawScene.Connection]
        let seed: Int64?
        let details: String
    }

    case document
    case isolate
    case jigsaw(JigsawContext)
}

struct TerrainRequestGate {
    private var request: (generation: Int, center: ColumnAddress)?
    mutating func accept(_ center: ColumnAddress, generation: Int) -> Bool {
        if let request, request.generation == generation, request.center == center { return false }
        request = (generation, center)
        return true
    }
}

@Observable @MainActor final class DocumentSession {
    private(set) var editing: EditingSession? {
        didSet {
            historyContext = nil
            paletteBrowsers = [:]
            oldValue?.isolationChanged = nil
            oldValue?.clipboardWillCopy = nil
            oldValue?.clipboardCopied = nil
            clipboardID = nil
            clipboardCopyRequest = nil
            editing?.isolationChanged = { [weak self] in
                guard let self else { return }
                if editing?.isolation == nil, let saved = isolationCamera {
                    isolationCamera = nil
                    camera = saved
                }
                updateTerrainDemand()
            }
            if let editing {
                editing.clipboardWillCopy = { [weak self, weak editing] in
                    guard let self, self.editing === editing, self.closing == false else { return }
                    self.clipboardCopyRequest = self.application.beginClipboardCopy()
                }
                editing.clipboardCopied = { [weak self, weak editing] value in
                    guard let self, let editing, self.editing === editing, !editing.retired, !self.closing,
                        let request = self.clipboardCopyRequest, self.application.clipboardRequest == request
                    else { return }
                    let snapshot = ClipboardSnapshot(value: value, anchor: editing.clipboardAnchor)
                    self.application.clipboard = snapshot
                    self.clipboardID = snapshot.id
                }
                preparePaletteBrowsers()
                historyContext = EditorHistoryContext(session: self, editing: editing)
            }
        }
    }
    let application: AppSession
    let role: DocumentRole
    var isIsolatedWorkspace: Bool { if case .isolate = role { true } else { false } }
    var isJigsawWorkspace: Bool { if case .jigsaw = role { true } else { false } }
    var jigsawScene: DocumentRole.JigsawContext? { if case .jigsaw(let scene) = role { scene } else { nil } }
    var templateFieldsShown = false {
        didSet { if oldValue, !templateFieldsShown { individual.cancel() } }
    }
    var isLocalWorkspace: Bool { if case .document = role { false } else { true } }
    var issues: IssueLog { application.issues }
    var catalog: DocumentCatalog { application.catalog }
    @ObservationIgnored let dialogs: WindowDialogs
    private(set) var documentName: String?
    var title: String { documentName.map { $0 + " — Structura" } ?? "Structura" }
    var status = "Open a world or structure"
    let dataWork = DataEditorWork()
    private var opening: DocumentOpenRequest?
    var openingStage: String? { opening?.stage }
    var openingName: String { opening?.name ?? "" }
    var openingFailure: DocumentOpenFailure? { opening?.failure }
    private(set) var terrainLoading: LoadingProgress?
    var loading: LoadingProgress? { opening?.loading }
    private(set) var destination = WorkspaceDestination.scene
    var replacementShown = false
    var copyOptionsShown = false
    var fileFragmentsShown = false
    let modelPlayback = ModelPlayback()
    let sceneAnimation = SceneEntityAnimation()
    private(set) var lastSceneTool = PointerTool.select
    private(set) var workspaceRevision: UInt64 = 0
    var details = ""
    var resourcePacks: [URL] {
        get { application.resourcePacks }
        set { application.resourcePacks = newValue }
    }
    var chosenClient: URL? {
        get { application.chosenClient }
        set { application.chosenClient = newValue }
    }
    var client: URL? { application.client }
    @ObservationIgnored private var currentInput: URL?
    private(set) var dimensions: [WorldDimension] = []
    private(set) var dimensionID = ""
    private(set) var worldEnvironment: WorldEnvironment?
    var worldDayTime: Int? { sceneEnvironment?.dayTime }
    var coordinates = ""
    var progress = 0.0
    var mapContentRevision: UInt64 = 0
    var input = ViewportInput()
    var lookMode: Bool { input.looking }
    var cursorMode: Bool { input.cursorMode && showsScene }
    @ObservationIgnored weak var inputViewport: MetalViewport?
    @ObservationIgnored var focusScene: (() -> Void)?
    @ObservationIgnored var cancelSceneGesture: (() -> Void)?
    @ObservationIgnored private var stopped = false
    var closing: Bool { stopped || exit.closed }
    var viewOptions = ViewOptions() {
        didSet {
            preferences.view = viewOptions
            if oldValue.showsCreatures != viewOptions.showsCreatures {
                scenePlayer.cancelPicking()
                editing?.selectionModel.picking.cancel()
                entityDrag.cancel()
                clearHover()
            }
        }
    }
    private(set) var terrainErrors = 0
    @ObservationIgnored private var terrainMessages = Set<String>()
    @ObservationIgnored private var terrainIssues = Set<String>()
    @ObservationIgnored private var recentWriteNoticeWorld: URL?
    let players: PlayerSession
    let scenePlayer = ScenePlayerSession()
    let entityDrag = EntityDragSession()
    let entityTransform = EntityTransformSession()
    let playerData = LatestTask()
    let inspection = SceneInspection()
    let wiki = WikiSession()
    let environment = CameraEnvironment()
    var hoverLabel: String { inspection.label }
    var hoverBlock: BlockPosition? { inspection.block }
    var entityShapes: EntityShapeCache? { workspace?.entityShapes }
    var hoverBox: OutlineBox? { inspection.outline }
    var sheet: WorkspaceSheet?
    @ObservationIgnored var sceneViewportSize = CGSize(width: 1040, height: 650)
    let framing = LatestTask()
    let instanceNavigation = LatestTask()
    var framingMessage: String?
    var lightingShown = false
    private(set) var sidePanelsShown = true
    var scenePanelWidth: CGFloat { 0 }
    var sceneOverlayFrames: [String: CGRect] = [:]
    var sceneOverlayExclusions: [CGRect] { sceneOverlayFrames.keys.sorted().compactMap { sceneOverlayFrames[$0] } }
    var toolControlsShown = false {
        didSet { if toolControlsShown != oldValue { toolControlsVisibilityRevision &+= 1 } }
    }
    @ObservationIgnored private(set) var toolControlsVisibilityRevision: UInt64 = 0
    var selectionInspector: (target: SelectionInspectorTarget, page: InspectorPage)?
    var selectionActions: SelectionActionsContext?
    var inspectorPage: InspectorPage?
    var inspectorBrushSettingsShown = false
    var toolControlsContext = ""
    var missingLightColumns = 0
    var paletteTab = ScenePaletteTab.blocks
    private(set) var paletteBrowsers: [ScenePaletteTab: ResourceBrowserSession] = [:]
    @ObservationIgnored private(set) var historyContext: EditorHistoryContext?
    let effectPlayback = EffectPlayback()
    let palettePlacement = LatestTask()
    private(set) var sceneInputRevision: UInt64 = 0
    var clipMode = ClipMode.off
    private(set) var heightRange = -64...319
    private(set) var maps: MapSession
    let atlas = WorldAtlasSession()
    var atlasReturn: WorkspaceDestination?
    var lastMapWasAtlas = false
    var atlasWorld: URL? { workspace?.source.structure == nil ? workspace?.source.world : nil }
    private(set) var cameraPresentation = CameraPresentation(FlightCamera())
    private(set) var flightSpeed = FlightCamera().speed
    @ObservationIgnored var camera = FlightCamera() {
        didSet {
            let updated = CameraPresentation(camera)
            if updated != cameraPresentation { cameraPresentation = updated }
            if camera.speed != flightSpeed { flightSpeed = camera.speed }
        }
    }
    @ObservationIgnored private var pendingCameraTurn: (camera: FlightCamera, orbit: Bool)?
    @ObservationIgnored private var workspace: DocumentWorkspace?
    var renderer: MetalRenderer? { workspace?.renderer }
    var coordinator: TerrainCoordinator? { workspace?.coordinator }
    var sceneMaterials: MaterialLibrary? { workspace?.materials }
    var sceneBounds: BlockSelection? { editing?.documentBounds ?? workspace?.source.structure?.bounds }
    let device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    var options: LaunchOptions { application.options }
    let preferences: WorkspacePreferences
    var isWorkshop: Bool { application.document !== self }
    private var ownsSharedContext: Bool { !isWorkshop || workshop.editor === self }
    var applicationRoot: DocumentSession { application.document ?? self }
    var exit: ApplicationExit { application.exit }
    var workshop: StructureWorkshop { application.workshop }
    var individual: IndividualSession { application.individual }
    var isolatedDocument: DocumentSession?
    var jigsawAssemblyDocument: DocumentSession?
    var isolationCamera: FlightCamera?
    private let cache: TerrainCache?
    private let setup: WorkPool
    private let diagnostics: PerformanceDiagnostics
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var documentGeneration: Int?
    @ObservationIgnored private var retirement: Task<Void, Never>?
    @ObservationIgnored private var openedAt = 0.0
    @ObservationIgnored private var lastHUD = 0.0
    @ObservationIgnored private var terrainRequests = TerrainRequestGate()
    @ObservationIgnored private var terrainActive = true
    @ObservationIgnored let terrainDemand = LatestTask()
    private var clipboardID: UUID?
    @ObservationIgnored private var clipboardCopyRequest: UUID?

    init(
        options: LaunchOptions, preferences: WorkspacePreferences = WorkspacePreferences(), issues: IssueLog? = nil,
        dialogs: WindowDialogs = WindowDialogs(), players: PlayerSession? = nil, application: AppSession? = nil, role: DocumentRole = .document,
        setup: WorkPool = WorkPool(name: "World setup", count: 1)
    ) {
        let application = application ?? AppSession(options: options, preferences: preferences, issues: issues)
        self.application = application
        self.role = role
        self.preferences = application.preferences
        self.dialogs = dialogs
        self.setup = setup
        maps = application.preferences.makeMapSession()
        self.players = players ?? PlayerSession(issues: application.issues)
        diagnostics = PerformanceDiagnostics(issues: application.issues)
        cache = application.options.cacheDirectory.map { TerrainCache(directory: $0) }
        viewOptions = application.preferences.view
        inspection.issues = application.issues
        self.players.acceptedChange = { [weak self] change in
            guard let self, let editing, !closing, self.players.world == change.player.world else { return }
            await recordPlayerChange(
                player: change.player, before: change.before, after: change.after, editing: editing,
                title: "Edit player data", beforeValue: change.beforeValue)
            await updatePlayerDisplay(change.player)
        }
        if application.document == nil { application.document = self }
    }

    func chooseShortcut(_ url: URL, available: Bool = true) {
        guard available, FileManager.default.fileExists(atPath: url.path) else {
            chooseWorld(replacing: url)
            return
        }
        Task { if await confirmClose(replacing: true) { open(url) } }
    }

    func retryOpening() {
        opening?.retry { [weak self] in
            guard let self else { return false }
            return await confirmClose(replacing: true)
        }
    }

    func dismissOpeningFailure() { opening?.dismissFailure() }

    func toggleSidePanels() {
        guard canNavigateWorkspace, !maps.shown else { return }
        freezePointerInput()
        sidePanelsShown.toggle()
        if !sidePanelsShown { focusScene?() }
        framing.cancel()
        framingMessage = nil
        updateMap(force: true)
    }

    func revealSidePanels() {
        guard !sidePanelsShown else { return }
        sidePanelsShown = true
        updateMap(force: true)
    }

    func sceneControlBounds(_ bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX + scenePanelWidth + 8, y: bounds.minY + 8, width: max(1, bounds.width - scenePanelWidth - 16),
            height: max(1, bounds.height - 16))
    }

    func open(
        _ input: URL, region: String? = nil, paletteIndex: Int = 0, preparedMaterials: MaterialLibrary? = nil, newStructure: Bool = false,
        preparedStructure: StructureSource? = nil, replacingRecentWorld: URL? = nil
    ) {
        guard !closing, !exit.busy else { return }
        if preparedStructure == nil, ["structurajigsaw", "zip"].contains(input.pathExtension.lowercased()) {
            applicationRoot.openJigsawFile(input)
            return
        }
        let activity = issues.beginActivity(command: "Open", screen: "Open", revision: editing?.documentRevision)
        let world = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        let clipboard = application.clipboard
        let previousOpening = opening?.cancel()
        if let loading, loading.finish(.cancelled) { issues.loading(loading) }
        generation += 1
        workspaceRevision &+= 1
        let ticket = generation
        let retirement = retirement
        terrainLoading = nil
        status = "Reading world and textures…"
        details = ""
        progress = 0
        let request = DocumentOpenRequest(name: world.lastPathComponent)
        opening = request
        let loading = request.loading
        terrainErrors = 0
        terrainMessages.removeAll()
        terrainIssues.removeAll()
        openedAt = CACurrentMediaTime()
        releaseInput(preservingPreview: true)
        let maps = preferences.makeMapSession()
        let packs = resourcePacks
        let assets = client
        let device = device
        let timestamp = openedAt

        request.start { [self] in
            defer {
                issues.endActivity(activity)
            }
            var prepared: DocumentWorkspace?
            await previousOpening?.value
            await retirement?.value
            guard ticket == generation, !Task.isCancelled else { return }
            do {
                if let current = editing {
                    await current.settleCurrentAction()
                    guard ticket == generation, !Task.isCancelled, self.editing === current else { return }
                }
                let opened = try await DocumentContent.open(world, region: region, paletteIndex: paletteIndex, structure: preparedStructure, using: setup)
                guard ticket == generation, !Task.isCancelled else { return }
                guard let device else { throw WorldError.invalid("Metal is unavailable on this Mac") }
                guard assets != nil || preparedMaterials != nil else { throw WorldError.invalid(MinecraftClient.missing) }
                let workspace = try await DocumentWorkspace.open(
                    source: opened.source, content: opened.content,
                    prepareMaterials: {
                        if let preparedMaterials { return preparedMaterials }
                        guard let assets else { throw WorldError.invalid(MinecraftClient.missing) }
                        return try await application.resources.load(from: assets, packs: packs, using: setup) { loading.update($0) }
                    }, device: device, openedAt: timestamp, materialStore: application.renderMaterials,
                    setup: setup, cache: cache, maps: maps, preferences: preferences, issues: issues, dialogs: dialogs, role: role,
                    progress: { step in
                        guard self.generation == ticket, !self.closing else { return }
                        request.update(step)
                    },
                    publish: { [weak self] update in
                        guard let self, self.documentGeneration == ticket, !self.closing else { return }
                        self.show(update)
                    },
                    changed: { [weak self] in
                        guard let self, self.documentGeneration == ticket, !self.closing else { return }
                        self.updateMap(force: true)
                    })
                guard ticket == generation, !Task.isCancelled else {
                    await workspace.retire().value
                    return
                }
                prepared = workspace
                try await workspace.connect(clipboard: clipboard?.value)
                guard ticket == generation, !Task.isCancelled else {
                    await workspace.retire().value
                    return
                }
                if ownsSharedContext { individual.cancel() }
                _ = retireDocument()
                self.maps = maps
                self.workspace = workspace
                documentGeneration = ticket
                currentInput = input
                self.input.prefersLook = true
                prepared = nil
                let source = workspace.source
                let structure = source.structure
                let materials = workspace.materials
                let location = source.location
                camera.position = location.position
                camera.yaw = location.yaw
                camera.pitch = location.pitch
                camera.position.y += options.heightOffset ?? 0
                camera.pitch = options.cameraPitch ?? camera.pitch
                documentName = location.name
                isolationCamera = nil
                dimensions = source.dimensions
                dimensionID = source.dimensionID
                worldEnvironment = source.environment
                players.world = source.profileWorld
                let height = source.height
                heightRange = structure.map { $0.bounds.lower.y...$0.bounds.upper.y } ?? height.minimum...(height.maximum - 1)
                let editing = workspace.editing
                let document = workspace.document
                self.editing = editing
                clipboardID = clipboard?.id
                if let clipboard { editing?.clipboardAnchor = clipboard.anchor }
                if let structure {
                    editing?.brushModel.placeBlocks = true
                    editing?.brushModel.planeY = structure.bounds.lower.y
                    self.input.prefersLook = false
                    if let candidate = framingCandidates(for: structure.bounds).first {
                        let center = (structure.bounds.lower.vector + structure.bounds.upper.vector + 1) / 2
                        let forward = SIMD3<Double>(camera.forward)
                        let depth = simd_dot(center - candidate.position, forward)
                        let initialDepth = simd_dot(center - location.position, forward)
                        camera.position = center + (candidate.position - center) * max(1, initialDepth / max(0.001, depth))
                        camera.position.y += options.heightOffset ?? 0
                    }
                }
                if newStructure, let editing {
                    editing.isNewStructure = true
                    if let structure, structure.clipboard.palette.allSatisfy(\.isAir), structure.clipboard.entities?.isEmpty != false,
                        structure.clipboard.objects.isEmpty
                    {
                        editing.clear()
                        editing.chooseMaterial("minecraft:stone")
                        editing.choosePointerTool(.paint)
                        destination = .scene
                        lastSceneTool = .paint
                        camera.yaw = 135
                        camera.pitch = 35
                        var center = (structure.bounds.lower.vector + structure.bounds.upper.vector) / 2 + 0.5
                        center.y = Double(structure.bounds.lower.y)
                        camera.position = center - SIMD3<Double>(camera.forward) * (simd_length(SIMD3<Double>(structure.bounds.dimensions)) * 0.9 + 4)
                        self.input.prefersLook = false
                    }
                }
                editing?.reviewDrafts = { [weak self] in self?.reviewNBTDrafts() }
                editing?.savedStructure = { [weak self, weak editing] source in
                    guard let self, let editing, self.editing === editing, !self.closing else { return }
                    self.currentInput = source.file
                    self.documentName = source.file.lastPathComponent
                }
                inspection.connect(document, materials: materials)
                inspection.targetChanged = { [weak editing] target in
                    guard let editing else { return }
                    let point = try? editing.brushEditInput(for: editing.brushModel.pointerTool).point(from: target)
                    let surface: SurfacePlacement.Surface?
                    if case .block(let hit) = target { surface = hit.placement } else { surface = nil }
                    editing.hoverBrush(at: point, surface: surface)
                }
                environment.connect(document, colors: materials.biomes)
                request.finishPreparation()
                focusScene?()
                guard ticket == generation, !Task.isCancelled else { return }
                for issue in source.openingIssues {
                    let environment = ["level.dat", "weather.dat", "world_clocks.dat"].contains(issue.file.lastPathComponent)
                    let prefix = source.structure != nil ? "Structure: " : environment ? "World environment: " : "Unable to read local player: "
                    issues.report(prefix + issue.description)
                }
                if let notice = source.writeNotice {
                    for issue in notice.issues { issues.report(issue.description, code: "world.recent_write_check") }
                    let root = (source.profileWorld ?? source.world).standardizedFileURL
                    if let message = notice.message {
                        if recentWriteNoticeWorld != root {
                            recentWriteNoticeWorld = root
                            issues.action(
                                "Recent world files", status: "information", started: ProcessInfo.processInfo.systemUptime,
                                details: [
                                    "world": root.path, "reason": message, "files": notice.files.map(\.path).joined(separator: "\n"),
                                    "radius": String(TerrainRange.blocks),
                                ])
                        }
                    } else if recentWriteNoticeWorld != root {
                        recentWriteNoticeWorld = nil
                    }
                }
                for issue in materials.resourceIssues { issues.report(issue) }
                if !source.dimensionID.isEmpty, materials.atmosphere.dimensions[source.dimensionID] == nil,
                    DimensionAtmosphere.builtin(source.dimensionID).sky == .unknown
                {
                    issues.report("Sky settings are unavailable for " + source.dimensionID + ". A neutral background is shown.")
                }
                if structure == nil {
                    let remembered = (source.profileWorld ?? source.world).standardizedFileURL.path
                    let replaced = replacingRecentWorld?.standardizedFileURL.path
                    let recent = preferences.recentWorlds.filter {
                        let path = URL(fileURLWithPath: $0).standardizedFileURL.path
                        return path != remembered && path != replaced
                    }
                    preferences.recentWorlds = [remembered] + recent
                    catalog.refreshWorlds()
                }
                updateMap(force: true)
                status = "Loading nearby terrain…"
                loading.update(LoadingStep(title: "Nearby terrain"))
                updateTerrainDemand()
                await terrainDemand.wait()
                guard ticket == generation, !Task.isCancelled else { return }

            } catch {
                await prepared?.retire().value
                guard ticket == generation, !closing else { return }
                if loading.finish(.failed) { issues.loading(loading) }
                status = "Could not open " + world.lastPathComponent
                let failure = DocumentOpenFailure(
                    name: world.lastPathComponent, error: error,
                    retry: { [weak self] in
                        self?.open(
                            input, region: region, paletteIndex: paletteIndex, preparedMaterials: preparedMaterials, newStructure: newStructure,
                            preparedStructure: preparedStructure, replacingRecentWorld: replacingRecentWorld)
                    })
                request.fail(failure)
                details = failure.message
                issues.report("Unable to open \(world.lastPathComponent): \(error.localizedDescription)")
                if let editing {
                    editing.statusModel.fileMessage =
                        "Unable to open \(world.lastPathComponent) · Still editing \(title.replacingOccurrences(of: " — Structura",with: ""))"
                }
                if region == nil, world.pathExtension.lowercased() == "litematic" {
                    await chooseLitematicRegion(world, reason: error.localizedDescription, generation: ticket)
                }
            }
        }
    }

    func cancelOpening() {
        guard openingStage != nil else { return }
        opening?.cancel()
        generation += 1
        if let loading, loading.finish(.cancelled) { issues.loading(loading) }
        status = "Opening cancelled"
        details = ""
        progress = 0
    }

    func waitForOpening() async {
        await opening?.waitForRetry()
        await opening?.wait()
    }

    private func retireDocument() -> Task<Void, Never> {
        selectionActions = nil
        dataWork.cancel()
        atlas.retire()
        wiki.reset()
        atlasReturn = nil
        lastMapWasAtlas = false
        terrainDemand.cancel()
        palettePlacement.cancel()
        lightingShown = false
        framingMessage = nil
        destination = .scene
        lastSceneTool = .select
        maps.shown = false
        documentGeneration = nil
        dialogs.cancel()
        releaseInput()
        maps.cancelPicking()
        let previous = retirement
        let current = workspace?.retire()
        framing.cancel()
        instanceNavigation.cancel()
        diagnostics.cancel()
        playerData.cancel()
        inspection.connect(nil)
        environment.connect(nil)
        editing = nil
        workspace = nil
        players.reset()
        entityTransform.reset()
        scenePlayer.reset()
        entityDrag.cancel()
        dimensions = []
        dimensionID = ""
        worldEnvironment = nil
        let task = Task {
            await current?.value
            await previous?.value
        }
        retirement = task
        return task
    }

    private func chooseLitematicRegion(_ file: URL, reason: String, generation: Int) async {
        guard
            let names = try? await setup.run({
                let bytes = try BoundedFile.read(file, limit: IOLimits.structureBytes, reason: "Structure file exceeds 64 MiB")
                return try LitematicFormat.regions(StructureFormat.decode(bytes, format: .litematic)).map(\.name)
            }), names.count > 1, self.generation == generation, !closing, !Task.isCancelled
        else { return }
        let alert = NSAlert()
        alert.messageText = "Choose a Litematic region"
        alert.informativeText = reason
        alert.addButton(withTitle: "Open region")
        alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        picker.addItems(withTitles: names)
        alert.accessoryView = picker
        let response = await dialogs.response(to: alert)
        guard self.generation == generation, !closing, !Task.isCancelled else { return }
        if response == .alertFirstButtonReturn, let name = picker.titleOfSelectedItem { open(file, region: name) }
    }

    var clipPlanes: (SIMD4<Float>, SIMD4<Float>) {
        guard clipMode != .off, let plane = maps.slice else { return (.zero, .zero) }
        let axis = maps.projection.depthAxis
        let position = camera.position[axis]
        func keep(above: Bool, of value: Double) -> SIMD4<Float> {
            var result = SIMD4<Float>.zero
            result[axis] = above ? 1 : -1
            result.w = Float(position - value) * (above ? 1 : -1)
            return result
        }
        if clipMode == .layer { return (keep(above: true, of: Double(plane)), keep(above: false, of: Double(plane + 1))) }
        return (maps.projection.reverseDepth ? keep(above: false, of: Double(plane + 1)) : keep(above: true, of: Double(plane)), .zero)
    }

    var sceneFilter: (@Sendable (BlockPosition) -> Bool)? {
        let isolation = editing?.isolationMask
        let section = editing?.roomVolumeSection
        let plane = clipMode == .off ? nil : maps.slice
        guard isolation != nil || plane != nil || section != nil else { return nil }
        let axis = BlockAxis.allCases[maps.projection.depthAxis]
        let reverse = maps.projection.reverseDepth
        let layer = clipMode == .layer
        return { p in
            guard isolation?.contains(p) != false else { return false }
            guard section?.contains(SIMD3(p.x, p.y, p.z)) != false else { return false }
            guard let plane else { return true }
            let value = p[axis]
            return layer ? value == plane : reverse ? value <= plane : value >= plane
        }
    }

    func invalidateSceneInput() { sceneInputRevision &+= 1 }

    func freezePointerInput(preservingPreview: Bool = false) {
        instanceNavigation.cancel()
        cancelSceneGesture?()
        invalidateSceneInput()
        scenePlayer.cancelPicking()
        editing?.selectionModel.picking.cancel()
        entityDrag.cancel()
        entityTransform.freeze()
        editing?.blockTransform.freeze()
        editing?.cancelGroupMovement()
        clearHover()
        editing?.cancelStroke()
        editing?.placement.freezePlacement()
        editing?.placement.freezeStamping(preservingPreview: preservingPreview)
    }

    func sceneRay(_ value: BlockRay) -> BlockRay {
        var ray = value
        if let coordinator = workspace?.coordinator {
            ray.entityColumns = { coordinator.entityColumns(for: $0, limit: $1) }
        }
        if ray.bounds == nil {
            let template = editing?.isStamping == true || editing?.preview?.isPlacement == true
            ray.bounds =
                selectedPointerTool == .paint || selectedPointerTool == .terrain
                ? (template ? editing?.buildingBounds : editing?.brushBounds) : editing?.editingBounds
        }
        ray.visible = sceneFilter
        if !viewOptions.showsCreatures {
            ray.entityVisible = { _ in false }
        } else if let mask = editing?.isolationMask, mask.entity != nil {
            ray.entityVisible = { mask.containsEntity($0) }
        }
        return ray
    }

    func releaseInput(preservingPreview: Bool = false) {
        let previewState = preservingPreview ? editing?.previewHistoryState : nil
        let previewGeneration = editing?.previewGeneration
        let restore = preservingPreview ? entityTransform.checkpoint(in: self) : nil
        pendingCameraTurn = nil
        freezePointerInput(preservingPreview: preservingPreview)
        if preservingPreview {
            restore?()
            if let previewState, editing?.previewGeneration != previewGeneration { editing?.restorePreviewHistory(previewState) }
        }
        camera.keys.removeAll()
        camera.inputAt = nil
        input.suspend()
    }

    func toggleLook() {
        guard canNavigateWorkspace, sheet == nil else { return }
        let looking = !input.prefersLook
        if !showsScene { showScene(preservingPreview: true) }
        if looking { startLooking() } else { startSelecting() }
    }

    func startSelecting() {
        pendingCameraTurn = nil
        camera.keys.removeAll()
        camera.inputAt = nil
        input.prefersLook = false
        input.rightButtonHeld = false
        focusScene?()
    }

    func startLooking() {
        releaseInput(preservingPreview: true)
        editing?.selectionModel.pickingCorner = nil
        input.prefersLook = true
        input.rightButtonHeld = false
        focusScene?()
    }

    func chooseResourcePack() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.zip]
        panel.directoryURL = WorldLocations.minecraftSaves.deletingLastPathComponent().appendingPathComponent("resourcepacks")
        panel.prompt = "Add pack"
        Task {
            guard let url = await chooseFile(panel), await confirmClose(replacing: true) else { return }
            resourcePacks.removeAll { $0 == url }
            resourcePacks.append(url)
            preferences.resourcePacks = resourcePacks
            reloadInput()
        }
    }

    func chooseClient() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowedContentTypes = UTType(filenameExtension: "jar").map { [$0] } ?? []
        panel.directoryURL = MinecraftClient.versions
        panel.prompt = "Use client"
        panel.message =
            "Choose the Minecraft Java \(MinecraftClient.preferredVersion) client JAR: versions/\(MinecraftClient.preferredVersion)/\(MinecraftClient.preferredVersion).jar. Its textures and models are read; no game code runs."
        Task {
            guard let url = await chooseFile(panel) else { return }
            await useClient(url)
        }
    }

    func useInstalledClient() { Task { await useClient(nil) } }

    private func useClient(_ url: URL?) async {
        guard await confirmClose(replacing: true) else { return }
        chosenClient = url
        preferences.client = url
        reloadInput()
    }

    func clearResourcePacks() {
        Task {
            guard await confirmClose(replacing: true) else { return }
            resourcePacks = []
            preferences.resourcePacks = []
            reloadInput()
        }
    }

    func chooseStructureView(region: String? = nil, paletteIndex: Int = 0) {
        guard let source = editing?.structure else { return }
        Task { if await confirmClose(replacing: true) { open(source.file, region: region, paletteIndex: paletteIndex) } }
    }

    private func reloadInput() {
        guard let world = currentInput else { return }
        open(world, region: editing?.structure?.region, paletteIndex: editing?.structure?.paletteIndex ?? 0)
    }

    func chooseWorld(replacing missing: URL? = nil) {
        let panel = NSOpenPanel()
        panel.title = missing == nil ? "Open world" : "Locate world"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder, UTType(filenameExtension: "dat") ?? .data]
        panel.directoryURL = WorldLocations.minecraftSaves
        panel.prompt = "Open"
        panel.message =
            missing.map { "\($0.lastPathComponent) is unavailable at \($0.path). Choose its new location or another world." }
            ?? "Open a Java world folder or its level.dat. Dimensions are available inside the world."
        Task {
            guard let url = await chooseFile(panel), await confirmClose(replacing: true) else { return }
            open(url, replacingRecentWorld: missing)
        }
    }

    func chooseFile(_ panel: NSSavePanel, allowingAttachedSheet: Bool = false) async -> URL? {
        guard !closing, !exit.busy, !Task.isCancelled else { return nil }
        let ticket = generation
        releaseInput(preservingPreview: true)
        let response = await dialogs.response(to: panel, allowingAttachedSheet: allowingAttachedSheet)
        guard ticket == generation, !closing, !exit.busy, !Task.isCancelled, response == .OK else { return nil }
        return panel.url
    }

    func show(_ update: StreamingStatus) {
        mapContentRevision &+= 1
        let current = Set(update.issues)
        for issue in current.subtracting(terrainIssues).sorted() {
            if issue == TerrainPacket.missingSavedLightIssue {
                issues.action("Saved world light", status: "unavailable", started: ProcessInfo.processInfo.systemUptime, details: ["reason": issue])
            } else {
                issues.report(issue, code: "world.record_notice")
            }
        }
        terrainIssues = current
        let messages = Set(update.errors)
        for error in messages.subtracting(terrainMessages).sorted().prefix(8) { issues.report("Terrain load error: \(error)") }
        terrainMessages = messages
        terrainErrors = update.failed
        progress = Double(update.processed) / Double(max(1, update.requested))
        let finished = update.active == 0 && (update.processed >= update.requested || update.failed > 0)
        let outcome: LoadingProgress.Outcome = update.failed > 0 ? .failed : .completed
        if openingStage == nil {
            loading?.update(LoadingStep(title: "Nearby terrain", completed: update.processed, total: update.requested))
            if update.requested > 0, finished, let loading, loading.finish(outcome) {
                issues.loading(loading)
                if outcome == .completed { recordPerformance(at: CACurrentMediaTime()) }
            }
        }
        let previous = terrainLoading?.snapshot.outcome
        if update.requested > 0, terrainLoading == nil || previous != nil && (update.active > 0 || previous != outcome) {
            terrainLoading = LoadingProgress(name: "Terrain", step: LoadingStep(title: "Loading terrain", total: update.requested))
        }
        terrainLoading?.update(LoadingStep(title: "Loading terrain", completed: update.processed, total: update.requested))
        if finished { terrainLoading?.finish(outcome) }
        status =
            finished
            ? update.failed > 0 ? "Terrain incomplete · \(update.failed) unavailable" : "Terrain ready"
            : "Loading terrain \(update.processed) / \(update.requested)"
        details =
            update.failed == 0
            ? "\(update.readCount) reads · \(update.reuseCount) reused · \(update.missing) empty or unfinished · Radius \(TerrainRange.blocks)"
            : "\(update.failed) unavailable columns · \(update.errors.first ?? "")"
    }

    func tick(at time: Double, delta: Double, fast: Bool) {
        if lookMode { flushCameraTurn() } else { pendingCameraTurn = nil }
        if !lookMode {
            camera.keys.removeAll()
            camera.inputAt = nil
        }
        let moved = lookMode && camera.advance(seconds: delta, time: time, fast: fast)
        if moved {
            maps.cancelPicking()
            updateMap()
        }
        if moved, terrainActive, editing?.isolation == nil, let coordinator {
            let position = camera.position
            if terrainRequests.accept(TerrainCoordinator.center(at: position), generation: generation) {
                Task { await coordinator.update(position: position) }
            }
        }
        if time - lastHUD > 0.2 {
            lastHUD = time
            issues.observeWorkspace(
                screen: editing?.isolation != nil ? "Isolate" : maps.shown ? "Map" : isWorkshop ? "Structure" : "World", revision: editing?.documentRevision)
            let text = String(format: "XYZ: %.1f %.1f %.1f · %.0f blocks/s", camera.position.x, camera.position.y, camera.position.z, camera.speed)
            if coordinates != text { coordinates = text }
        }
        if workspace != nil { recordPerformance(at: time) }
    }

    func setTerrainActive(_ active: Bool) {
        guard !closing, terrainActive != active else { return }
        terrainActive = active
        updateTerrainDemand()
    }

    private func updateTerrainDemand() {
        guard !closing, let coordinator else { return }
        let paused = !terrainActive || editing?.isolation != nil
        terrainDemand.start { [weak self] ticket in
            guard let self, terrainDemand.accepts(ticket), self.coordinator === coordinator else { return }
            await coordinator.setSuspended(paused)
            guard terrainDemand.accepts(ticket), self.coordinator === coordinator else { return }
            if !paused { await coordinator.update(position: camera.position) }
        }
    }

    func performanceReport(details: Bool = false) async throws -> Data {
        let ticket = generation
        let report = try await diagnostics.collect(
            workspace: workspace, source: details ? currentInput?.path : currentInput?.lastPathComponent, camera: camera.position,
            opening: loading?.snapshot, saving: editing?.statusModel.saveProgress?.snapshot)
        guard ticket == generation, !closing else { throw CancellationError() }
        return report
    }

    func copyPerformanceReport() {
        diagnostics.copy { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.performanceReport(details: true)
        }
    }

    private func recordPerformance(at time: Double) {
        guard !closing else { return }
        diagnostics.record(at: time) { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.performanceReport()
        }
    }

    func updateMap(force: Bool = false) {
        guard !closing, !isLocalWorkspace, !workshop.isJigsawRoom else { return }
        let sideVisible = sidePanelsShown && !maps.shown
        maps.update(position: camera.position, sideVisible: sideVisible, force: force)
    }

    func mapClick(_ point: CGPoint, size: CGSize, teleport: Bool, frame: MapFrame? = nil, extending: Bool = false) {
        guard let frame = frame ?? maps.frame, MapInteraction.contains(point, size: size) else { return }
        let x = point.x / size.width
        let z = point.y / size.height
        guard frame.containsTerrain(x: x, z: z) else { return }
        let known = maps.exactPosition(in: frame, x: x, z: z)
        let p = known ?? frame.position(x: x, z: z)
        mapClick(p, teleport: teleport, exact: known != nil, projection: frame.geometry?.projection ?? .top, extending: extending)
    }

    func mapClick(_ p: BlockPosition, teleport: Bool, exact: Bool, projection: OrthographicProjection, extending: Bool = false) {
        maps.marker = p
        guard let editing else { return }
        maps.cancelPicking()
        if !exact, teleport || maps.shown,
            maps.resolvePoint(
                p, projection: projection,
                completion: { [weak self, weak editing] result in
                    guard let self, let editing, self.editing === editing else { return }
                    switch result {
                    case .success(let point):
                        if teleport, let point {
                            goToMapPoint(point, exact: true, projection: projection)
                        } else if let point {
                            mapClick(point, teleport: false, exact: true, projection: projection, extending: extending)
                        } else {
                            details = "This map point has no exact blocks to select"
                        }
                    case .failure(let error):
                        details = maps.pointFailure ?? error.localizedDescription
                        if MapIssue(error) != nil { issues.report(details, code: "map.pick") }
                    }
                })
        {
            return
        }
        if teleport, exact {
            goToMapPoint(p, exact: true, projection: projection)
        } else if maps.shown, prepareMapSelection() {
            editing.selectMapPoint(p, exact: exact, extending: extending && !teleport)
        }
    }

    private func goToMapPoint(_ point: BlockPosition, exact: Bool, projection: OrthographicProjection) {
        var destination = point.vector + SIMD3(0.5, 0, 0.5)
        if exact {
            destination[projection.depthAxis] += projection.reverseDepth ? 2 : -2
        } else if projection.depthAxis == 1 {
            destination.y = camera.position.y
        }
        if maps.shown { toggleMap() }
        releaseInput()
        moveCamera(to: destination)
    }

    func selectMapEntity(_ marker: MapEntity) {
        guard let editing, !editing.busy, editing.preview == nil, !editing.brushModel.strokeActive else { return }
        maps.marker = nil
        guard prepareMapSelection() else { return }
        maps.cancelPicking()
        if MapMarkerLayout.same(marker.entity, scenePlayer.entity) {
            scenePlayer.selectDisplayed(editing: editing)
            return
        }
        scenePlayer.clear()
        if let entity = marker.entity { editing.selectCreature(entity) } else { editing.selectCreature(at: marker.position) }
    }

    func hover(_ ray: BlockRay?) {
        guard canPickScene || canBrushScene else {
            inspection.clear()
            return
        }
        var ray = ray.map(sceneRay)
        ray?.placementNames = editing?.brushPlacementNames ?? []
        let painting = selectedPointerTool == .paint && paletteTab == .blocks
        let input = editing.map { $0.brushEditInput(for: $0.brushModel.pointerTool) }
        inspection.update(
            cursorMode && editing?.placement.followsCursor == false ? ray : nil,
            entities: canPickScene || input?.targetsEntities == true,
            placing: painting ? editing?.brushModel.placeBlocks : nil, planeY: editing?.buildPlaneY)
    }

    func clearHover() { inspection.clear() }

    func showWorkspace(_ destination: WorkspaceDestination, tool: PointerTool? = nil, preservingPreview: Bool = false) {
        guard canNavigateWorkspace else { return }
        if commandContext == .jigsaw, destination != .scene { return }
        if isLocalWorkspace || workshop.isJigsawRoom, case .map = destination { return }
        if isLocalWorkspace || workshop.isJigsawRoom, case .atlas = destination { return }
        if let dataEditor, dataEditor.target == .player {
            switch destination {
            case .data(let context) where context.target == .player && context.playerID == dataEditor.playerID: break
            default: players.cancelFieldInput()
            }
        }
        if case .atlas = destination {} else { atlas.pause() }
        let historyNavigation = destination == .tools(.history) || self.destination == .tools(.history)
        if !historyNavigation {
            replacementShown = false
            copyOptionsShown = false
        }
        cancelDataPreview()
        workspaceRevision &+= 1
        if case .scene = destination {} else { palettePlacement.cancel() }
        if templateFieldsShown {
            templateFieldsShown = false
            individual.cancel()
        }
        playerData.cancel()
        releaseInput(preservingPreview: preservingPreview || historyNavigation)
        sheet = nil
        maps.cancelPicking()
        maps.shown = false
        maps.returnToScene()
        if case .scene = self.destination, let editing { lastSceneTool = editing.brushModel.pointerTool }
        if let tool { lastSceneTool = tool }
        self.destination = destination
        switch destination {
        case .scene:
            editing?.restorePointerTool(lastSceneTool)
            updateMap()
            focusScene?()
        case .map(let projection):
            maps.update(position: camera.position, sideVisible: false)
            maps.shown = true
            maps.focus(projection)
        case .atlas: break
        case .tools:
            if showsScene { editing?.restorePointerTool(.select) }
            revealSidePanels()
            if showsScene { focusScene?() }
        case .data: revealSidePanels()
        }
    }

    @discardableResult func prepareMapSelection() -> Bool {
        guard canChangeEditorMode, let editing, editing.preview == nil, !editing.brushModel.strokeActive else { return false }
        if showsScene {
            choosePointerTool(.select)
        } else {
            lastSceneTool = .select
            editing.choosePointerTool(.select)
        }
        return true
    }

    func toggleMap() {
        guard canNavigateWorkspace, !isLocalWorkspace, !workshop.isJigsawRoom else { return }
        if case .map = destination {
            showScene(preservingPreview: true)
        } else if case .atlas = destination {
            closeAtlas()
        } else {
            if dataEditor != nil, editing?.busy == true { editing?.cancel() }
            if lastMapWasAtlas, atlasDisabledReason == nil { openAtlas() } else { showWorkspace(.map(nil)) }
        }
    }

    func openMap(_ projection: OrthographicProjection) {
        guard !isLocalWorkspace, !workshop.isJigsawRoom else { return }
        lastMapWasAtlas = false
        showWorkspace(.map(projection))
    }

    func frameHistory(_ bounds: BlockSelection) { frame(bounds) }

    func frameSelection() {
        guard let editing else { return }
        if let history = editing.historyInspection {
            frame(history.bounds)
            return
        }
        if let player = scenePlayer.selected, let position = player.position {
            goToObject(position + SIMD3(0, 0.9, 0), entity: scenePlayer.selectedEntity, playerID: player.id)
            return
        }
        let virtual = editing.virtualStructure.flatMap { value in value.origin.map { value.value.selection(at: $0) } }
        guard
            let box = editing.preview?.extent ?? virtual ?? editing.displayedGroup?.bounds ?? editing.selection
                ?? (editing.structure == nil ? nil : editing.documentBounds)
                ?? editing.structure?.bounds
        else { return }
        frame(box)
    }

    private func framingCandidates(for box: BlockSelection) -> [SelectionFraming.Candidate] {
        let viewport = sceneViewportSize
        let left = framingLeftInset
        let right = framingRightInset
        return SelectionFraming.candidates(
            for: box, forward: SIMD3(camera.forward),
            visibleAspect: Double(max(1, viewport.width - left - right) / max(1, viewport.height)), tangent: Double(CameraSnapshot.tangent),
            viewportAspect: Double(max(1, viewport.width) / max(1, viewport.height)), horizontalOffset: Double((left - right) / max(1, viewport.width)))
    }

    private var framingContext: CGRect? {
        guard sidePanelsShown, toolControlsShown, !isFlying, toolControlsContext == activeToolControlsContext else { return nil }
        let rect = sceneOverlayFrames.filter { $0.key == "overlay.context" || $0.key.hasPrefix("overlay.context.") }
            .values.reduce(CGRect.null) { $0.union($1) }
        return rect.isNull ? nil : rect
    }

    private var framingSelectionOverlay: CGRect? {
        guard sidePanelsShown, showsScene, !maps.shown, !atlasShown, let editing,
            WorkspaceSelectionOverlay.hasSelection(in: self, editing: editing)
        else { return nil }
        let rect = sceneOverlayFrames.filter { $0.key == "overlay.selection.model" || $0.key.hasPrefix("overlay.selection.controls.") }
            .values.reduce(CGRect.null) { $0.union($1) }
        return rect.isNull || rect.isEmpty ? nil : rect
    }

    private var framingLeftInset: CGFloat {
        var inset = max(scenePanelWidth, framingContext?.maxX ?? 0)
        if framingSelectionOverlay != nil,
            let controls = sceneOverlayFrames.filter({ $0.key == "overlay.tools" || $0.key == "overlay.actions" }).values.map(\.maxX).max()
        {
            inset = max(inset, controls + Appearance.grid * 2)
        }
        return inset
    }

    private var framingRightInset: CGFloat {
        guard let overlay = framingSelectionOverlay else { return 0 }
        return max(0, sceneViewportSize.width - overlay.minX + Appearance.grid * 2)
    }

    private func frame(_ box: BlockSelection, target: Bool = false, playerID: String? = nil) {
        guard let editing else { return }
        let initialCamera = cameraPresentation
        let document = editing.document
        let request = editing.selectionRequest
        let visibility = sceneFilter
        let selectionVersion = editing.selectionModel.targetVersion
        let isolation = editing.isolationMask
        let searchGeneration = editing.search.generation
        let revision = editing.documentRevision
        let playerRevision = scenePlayer.revision
        let viewport = sceneViewportSize
        let left = framingLeftInset
        let right = framingRightInset
        guard viewport.width - left - right > 0 else {
            framing.cancel()
            framingMessage = "Close tool controls or hide side panels to frame the selection."
            return
        }
        let context = framingContext
        let contextID = activeToolControlsContext
        let candidates = framingCandidates(for: box)
        framingMessage = "Finding a clear view…"
        framing.start { [weak self, weak editing] ticket in
            guard let self, let editing else { return }
            do {
                let search = try await editing.previewPool.runCancellable { check in
                    try check()
                    let search = SelectionFraming.search(candidates, bounds: box)
                    let allowed = isolation.map { Set($0.entity == nil ? $0.source.columns : []).union($0.additions.map(\.column)) }
                    return (search.candidates, search.columns.filter { allowed?.contains($0) != false }.sorted())
                }
                let captured = try await Self.framingColumns(search.1, document: document)
                let result = try await editing.previewPool.runCancellable { check in
                    try SelectionFraming.best(search.0, bounds: box, columns: captured, visibility: visibility, check: check)
                }
                let currentRevision = await document.revision
                guard framing.accepts(ticket), self.editing === editing, editing.selectionRequest == request, cameraPresentation == initialCamera,
                    editing.selectionModel.targetVersion == selectionVersion,
                    playerID == nil || scenePlayer.revision == playerRevision && scenePlayer.selected?.id == playerID,
                    editing.search.generation == searchGeneration, currentRevision == revision, sceneViewportSize == viewport,
                    framingLeftInset == left, framingRightInset == right, framingContext == context,
                    activeToolControlsContext == contextID
                else {
                    if framing.accepts(ticket) { framingMessage = nil }
                    return
                }
                let unavailable =
                    target ? "No clear view of this target · Load the area or use Cut/Layer" : "Selection is enclosed · Isolate to inspect it clearly"
                guard let result else {
                    framingMessage = unavailable
                    return
                }
                let missingTarget = isolation?.entity == nil && (captured[box.lower.column] == nil || captured[box.upper.column] == nil)
                if target, !result.cameraClear || result.visibleProbes == 0 || missingTarget {
                    framingMessage = unavailable
                    return
                }
                let forward = result.camera.forward
                camera.yaw = atan2(-forward.x, forward.z) * 180 / Double.pi
                camera.pitch = asin(-forward.y) * 180 / Double.pi
                moveCamera(to: result.camera.position)
                framingMessage = !result.cameraClear || result.visibleProbes < 5 ? unavailable : nil
            } catch is CancellationError { if framing.accepts(ticket) { framingMessage = nil } } catch {
                if framing.accepts(ticket) {
                    framingMessage = error.localizedDescription
                    editing.fail(error)
                }
            }
        }
    }

    func waitForFraming() async { await framing.wait() }

    nonisolated private static func framingColumns(_ addresses: [ColumnAddress], document: WorldDocument) async throws -> [ColumnAddress: ChunkColumn] {
        try await withThrowingTaskGroup(of: (ColumnAddress, ChunkColumn?).self) { group in
            var next = min(6, addresses.count)
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for address in addresses.prefix(next) { group.addTask { (address, try await document.buildingColumn(address)) } }
            while let (address, column) = try await group.next() {
                try Task.checkCancellation()
                columns[address] = column
                if next < addresses.count {
                    let address = addresses[next]
                    next += 1
                    group.addTask { (address, try await document.buildingColumn(address)) }
                }
            }
            return columns
        }
    }

    private var structureViewCenter: SIMD3<Double>? {
        guard canOrbitScene, let bounds = editing?.isolation ?? editing?.preview?.extent ?? editing?.selection ?? sceneBounds else {
            return nil
        }
        return (bounds.lower.vector + bounds.upper.vector) / 2 + 0.5
    }

    func orbitStructure(dx: Double, dy: Double, time: Double) {
        flushCameraTurn()
        guard let center = structureViewCenter else { return }
        camera.orbit(around: center, dx: dx, dy: dy, time: time)
    }

    func queueCameraTurn(dx: Double, dy: Double, time: Double) {
        guard dx.isFinite, dy.isFinite, time.isFinite else { return }
        var next = pendingCameraTurn?.camera ?? camera
        let orbit = canOrbitScene && !input.prefersLook
        if orbit, let center = structureViewCenter { next.orbit(around: center, dx: dx, dy: dy, time: time) } else { next.turn(dx: dx, dy: dy, time: time) }
        pendingCameraTurn = (next, orbit)
    }

    func flushCameraTurn() {
        guard let pending = pendingCameraTurn else { return }
        pendingCameraTurn = nil
        var next = camera
        next.yaw = pending.camera.yaw
        next.pitch = pending.camera.pitch
        next.inputAt = pending.camera.inputAt
        if pending.orbit { next.position = pending.camera.position }
        camera = next
    }

    func zoomStructure(factor: Double, time: Double = ProcessInfo.processInfo.systemUptime) {
        flushCameraTurn()
        guard let center = structureViewCenter else { return }
        camera.zoom(around: center, factor: factor, time: time)
    }

    func look(at block: BlockPosition, from projection: OrthographicProjection) {
        var toward = SIMD3<Double>.zero
        toward[projection.depthAxis] = projection.reverseDepth ? 1 : -1
        switch projection {
        case .top: camera.pitch = 89
        case .bottom: camera.pitch = -89
        case .north:
            camera.pitch = 0
            camera.yaw = 0
        case .south:
            camera.pitch = 0
            camera.yaw = 180
        case .east:
            camera.pitch = 0
            camera.yaw = 90
        case .west:
            camera.pitch = 0
            camera.yaw = 270
        }
        moveCamera(to: block.vector + 0.5 + toward * 12)
    }

    func look(at point: SIMD3<Double>) {
        camera.pitch = 30
        moveCamera(to: point - SIMD3<Double>(camera.forward) * 8)
    }

    @discardableResult func goToObject(_ point: SIMD3<Double>, entity: WorldEntity? = nil, playerID: String? = nil) -> Task<Void, Never>? {
        guard let cell = BlockPosition.containingIfValid(point), editing != nil else { return nil }
        sheet = nil
        freezePointerInput()
        startSelecting()
        var bounds = BlockSelection(cell, cell)
        if let box = entity.flatMap(EntityBounds.box), let lower = BlockPosition.containingIfValid(box.lower),
            let upper = BlockPosition.containingIfValid(box.upper - SIMD3(repeating: 0.001))
        {
            bounds = BlockSelection(lower, upper)
        }
        frame(bounds, target: true, playerID: playerID)
        return framing.task
    }

    @discardableResult func goToPlayer(_ player: PlayerData, select: Bool = false) -> Task<Void, Never>? {
        guard let position = player.position else { return nil }
        return goToPlayerLocation(PlayerDestination(position: position, dimension: player.dimension), player: player, select: select)
    }

    @discardableResult func goToPlayerLocation(_ location: PlayerDestination, player: PlayerData? = nil, select: Bool = false) -> Task<Void, Never>? {
        guard canNavigateWorkspace else { return nil }
        sheet = nil
        if location.dimension == dimensionID {
            closeDataEditor()
            if let player {
                showPlayer(player)
                if select { return framePlayerInstance(player) }
                return goToObject(location.position + SIMD3(0, 0.9, 0), entity: ScenePlayerSession.makeEntity(player))
            }
            look(at: location.position + SIMD3(0, 0.9, 0))
            startLooking()
        } else if let dimension = dimensions.first(where: { $0.id == location.dimension }) {
            let request = PlayerNavigationRequest(location: location, player: player, storage: dimension.storage, editing: editing)
            return Task {
                guard await confirmClose(replacing: true), self.editing === request.editing, !closing else { return }
                open(request.storage, preparedMaterials: request.editing?.exportMaterials)
                let ticket = generation
                await opening?.wait()
                guard generation == ticket, dimensionID == request.location.dimension, !closing else { return }
                if let player = request.player {
                    showPlayer(player)
                    if select {
                        await framePlayerInstance(player)?.value
                    } else {
                        await goToObject(request.location.position + SIMD3(0, 0.9, 0), entity: ScenePlayerSession.makeEntity(player))?.value
                    }
                } else {
                    look(at: request.location.position + SIMD3(0, 0.9, 0))
                    startLooking()
                }
            }
        } else {
            issues.report("This dimension has no saved terrain: " + location.dimension)
        }
        return nil
    }

    private func framePlayerInstance(_ player: PlayerData) -> Task<Void, Never>? {
        guard let editing else { return nil }
        let navigation = workspaceRevision
        let input = sceneInputRevision
        let initialCamera = cameraPresentation
        let selection = editing.selectionModel.targetVersion
        let selected = scenePlayer.selected.map { _ in player.id }
        return Task { [weak self, weak editing] in
            guard let self, let editing else { return }
            await waitForPlayerGeometry()
            guard !Task.isCancelled, canNavigateWorkspace, self.editing === editing, dimensionID == player.dimension,
                workspaceRevision == navigation, sceneInputRevision == input, cameraPresentation == initialCamera,
                editing.selectionModel.targetVersion == selection, scenePlayer.selected?.id == selected,
                scenePlayer.displayed?.id == player.id, scenePlayer.displayed?.player == player.player, let position = player.position
            else { return }
            scenePlayer.selectDisplayed(editing: editing)
            await goToObject(position + SIMD3(0, 0.9, 0), entity: scenePlayer.selectedEntity, playerID: player.id)?.value
        }
    }

    func hidePlayer() async {
        if scenePlayer.selected != nil { editing?.projections.update(nil) }
        await scenePlayer.hide(renderer: renderer)
        mapContentRevision &+= 1
    }

    func showPlayer(_ player: PlayerData, coalescing: Bool = false) {
        guard !closing, let editing, let renderer else { return }
        scenePlayer.prepare(player, editing: editing, renderer: renderer, shapes: entityShapes, coalescing: coalescing) { [weak self, weak editing] in
            guard let self, let editing, self.editing === editing, !self.closing else { return }
            self.mapContentRevision &+= 1
        }
    }

    func waitForPlayerGeometry() async { await scenePlayer.waitForGeometry() }

    func pickTarget(_ ray: BlockRay, extending: Bool, framing: Bool = false) {
        guard canPickScene, let editing, !editing.busy, editing.brushModel.pointerTool == .select, editing.preview == nil else { return }
        let ray = sceneRay(ray)
        let input = sceneInputRevision
        let initialCamera = cameraPresentation
        let onSelection: (@MainActor () -> Void)?
        if framing && !extending {
            onSelection = { [weak self, weak editing] in
                guard let self, let editing, self.editing === editing, self.canPickScene,
                    self.sceneInputRevision == input, self.cameraPresentation == initialCamera
                else { return }
                self.frameSelection()
            }
        } else {
            onSelection = nil
        }
        if ray.additionalEntities.isEmpty {
            scenePlayer.clear()
            editing.pick(ray, extending: extending, onSelection: onSelection)
        } else {
            scenePlayer.pick(ray, editing: editing, extending: extending, onSelection: onSelection)
        }
    }

    var hasSelection: Bool {
        editing?.selection != nil || editing?.selectedGroup != nil || editing?.virtualStructure != nil || scenePlayer.selected != nil
    }

    func clearSelection() {
        freezePointerInput()
        entityTransform.cancel(in: self)
        editing?.blockTransform.cancel()
        scenePlayer.clear()
        if editing?.focusRegion() != true { editing?.clear() }
    }

    @discardableResult func cancelGhost() -> Bool {
        if entityTransform.hasPlayerPreview {
            entityTransform.cancel(in: self)
            return true
        }
        guard let editing,
            editing.preview != nil || editing.preparingGroupMove || editing.brushModel.strokeActive || editing.placement.drawingStructureStroke
                || editing.preparing
        else { return false }
        entityDrag.cancel()
        entityTransform.cancel(in: self)
        editing.cancel()
        return true
    }

    func editSelectedPlayer(tab: DataEditorTab = .fields, inventoryKey: String = "Inventory") {
        guard canNavigateWorkspace, let editing, let player = scenePlayer.selected, !players.busy else { return }
        if players.selected?.id == player.id, players.selected?.world == player.world {
            openPlayerDataEditor(tab: tab, inventoryKey: inventoryKey)
            return
        }
        playerData.start { [self] ticket in
            await players.loadIfNeeded()
            guard playerData.accepts(ticket), self.editing === editing, scenePlayer.selected?.id == player.id,
                canNavigateWorkspace, players.profiles.contains(where: { $0.id == player.id && $0.world == player.world })
            else { return }
            let selected = await players.choose(player.id)
            guard selected, playerData.accepts(ticket), self.editing === editing, scenePlayer.selected?.id == player.id, canNavigateWorkspace else { return }
            openPlayerDataEditor(tab: tab, inventoryKey: inventoryKey)
        }
    }

    func rotateCamera(to angles: SIMD2<Double>) {
        guard angles.x.isFinite, angles.y.isFinite, (-90...90).contains(angles.y) else { return }
        pendingCameraTurn = nil
        maps.cancelPicking()
        var updated = camera
        updated.yaw = angles.x
        updated.pitch = angles.y
        updated.inputAt = ProcessInfo.processInfo.systemUptime
        camera = updated
    }

    func moveCamera(to position: SIMD3<Double>) {
        pendingCameraTurn = nil
        maps.cancelPicking()
        camera.position = position
        let coordinator = coordinator
        if terrainActive, editing?.isolation == nil { Task { await coordinator?.update(position: position) } }
        updateMap(force: true)
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        dataWork.retire()
        modelPlayback.select(.still)
        sceneAnimation.reset()
        atlas.retire()
        wiki.retire()
        generation += 1
        if ownsSharedContext {
            individual.cancel()
            catalog.stop()
        }
        if !isWorkshop { workshop.opening?.cancelOpening() }
        dialogs.cancel()
        releaseInput()
        opening?.cancel()
        terrainLoading?.finish(.cancelled)
        if let loading, loading.finish(.cancelled) { issues.loading(loading) }
        workspace?.stopAcceptingChanges()
        scenePlayer.cancelPreparation()
        playerData.cancel()
        players.reset()
        maps.cancelPicking()
        inspection.connect(nil)
        environment.connect(nil)
        framing.cancel()
        instanceNavigation.cancel()
        diagnostics.cancel()
    }

    var availableClipboard: BlockClipboard? {
        if let shared = application.clipboard, clipboardID != shared.id { return shared.value }
        return editing?.clipboard ?? application.clipboard?.value
    }

    var originalClipboardPasteUnavailable: String? {
        if let shared = application.clipboard, clipboardID != shared.id { return "Choose a destination for the copy from another document" }
        guard let editing else { return "Open a document first" }
        return editing.originalPasteUnavailable
    }

    var canRestoreCopiedSelection: Bool {
        if let shared = application.clipboard, clipboardID != shared.id { return false }
        return editing?.canRestoreCopiedSelection == true
    }

    func adoptClipboard() {
        guard let editing, let shared = application.clipboard, clipboardID != shared.id else { return }
        editing.retainClipboard(shared.value)
        editing.clipboardAnchor = shared.anchor
        clipboardID = shared.id
    }

    func confirmClose(replacing: Bool = false) async -> Bool {
        guard !closing, !exit.busy, !Task.isCancelled else { return false }
        if isJigsawWorkspace { return true }
        guard let editing else { return true }
        let ticket = generation
        await editing.settleCurrentAction()
        let state = await editing.document.status()
        let playerRevision = players.revision
        let nbtRevision = editing.objectModel.drafts.revision
        guard ticket == generation, !closing, !exit.busy, !Task.isCancelled else { return false }
        guard state.isDirty || editing.objectModel.drafts.isDirty || editing.isNewStructure || players.hasUnsavedChanges || players.hasUnacceptedInput else {
            return true
        }
        releaseInput(preservingPreview: replacing)
        let alert = NSAlert()
        alert.messageText = replacing ? "Save changes to \(title) before replacing it?" : "Save changes before closing?"
        if replacing {
            alert.informativeText =
                isIsolatedWorkspace
                ? "This replaces the Isolate document. Save writes its edits; Don't Save replaces it without writing. Your source document stays open."
                : "Save writes your edits. Don't Save replaces this document without writing. An error or cancellation leaves your current work available."
        } else {
            alert.informativeText = "Save writes your edits. Don't Save discards unsaved changes."
        }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        let response = await dialogs.response(to: alert)
        guard ticket == generation, !closing, !exit.busy, !Task.isCancelled, self.editing === editing else { return false }
        switch response {
        case .alertFirstButtonReturn:
            do {
                try await editing.validateUnsavedChanges()
                try await players.saveAll()
                try await editing.saveUnsavedChanges()
                let unsaved = await editing.needsSaving()
                return ticket == generation && !closing && !exit.busy && !players.hasUnsavedChanges && !players.hasUnacceptedInput && !unsaved
            } catch is CancellationError {
                return false
            } catch {
                guard ticket == generation, !closing, !exit.busy, !Task.isCancelled else { return false }
                issues.report(error.localizedDescription)
                _ = await dialogs.response(to: NSAlert(error: error))
                return false
            }
        case .alertSecondButtonReturn:
            do {
                guard players.revision == playerRevision, !players.busy else { throw WorldError.invalid("Player data changed while the confirmation was open") }
                guard editing.objectModel.drafts.revision == nbtRevision else { throw WorldError.invalid("NBT drafts changed while the confirmation was open") }
                if replacing {
                    guard await editing.document.revision == state.revision else {
                        throw WorldError.invalid("The document changed while the confirmation was open")
                    }
                } else {
                    try await editing.document.discardUnsavedChanges(expectedRevision: state.revision)
                    try players.discardChanges(expectedRevision: playerRevision)
                    editing.objectModel.drafts.discard()
                }
                return ticket == generation && !closing && !exit.busy
            } catch is CancellationError {
                return false
            } catch {
                issues.report(error.localizedDescription)
                return false
            }
        default: return false
        }
    }

    func shutdown(drainRendering: Bool = true) async {
        terrainDemand.cancel()
        if ownsSharedContext { issues.stopObservingWorkspace() }
        destination = .scene
        lastSceneTool = .select
        maps.shown = false
        stop()
        if !isWorkshop { for child in workshop.documents { await child.shutdown(drainRendering: drainRendering) } }
        let current = workspace?.retire(drainRendering: drainRendering)
        if current == nil { await maps.retire().value }
        if !drainRendering { await cache?.stop() }
        await opening?.wait()
        await retirement?.value
        await current?.value
        await players.waitForSaving()
        guard drainRendering else { return }
        await cache?.flush()
    }

}

@MainActor private final class PlayerNavigationRequest {
    let location: PlayerDestination
    let player: PlayerData?
    let storage: URL
    let editing: EditingSession?

    init(location: PlayerDestination, player: PlayerData?, storage: URL, editing: EditingSession?) {
        self.location = location
        self.player = player
        self.storage = storage
        self.editing = editing
    }
}

extension DocumentSession {
    func updateDataContext(tab: DataEditorTab? = nil, inventoryKey: String? = nil) {
        guard case .data(var context) = destination else { return }
        if let tab { context.tab = tab }
        if let inventoryKey { context.inventoryKey = inventoryKey }
        destination = .data(context)
    }

    func preparePaletteBrowsers() {
        guard paletteBrowsers.isEmpty else { return }
        paletteBrowsers = Dictionary(
            uniqueKeysWithValues: ScenePaletteTab.allCases.map { tab in
                (tab, ResourceBrowserSession(materials: editing?.exportMaterials, kind: tab.kind.resourceKind, accepts: { tab.accepts($0) }))
            })
    }
}
