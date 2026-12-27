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
import Formats
import Inspection
import Jigsaw
import JigsawCore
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
        let parts: [JigsawAssembly.PartBounds]
        let seed: Int64?
        let details: String
    }

    case document
    case isolate
    case jigsaw(JigsawContext?)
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
                editing.clipboardCopied = { [weak self, weak editing] value, metadata in
                    guard let self, let editing, self.editing === editing, !editing.retired, !self.closing,
                        let request = self.clipboardCopyRequest, self.application.clipboardRequest == request
                    else { return }
                    let snapshot = ClipboardSnapshot(value: value, anchor: editing.clipboardAnchor, name: metadata?.name ?? "Copy", tags: metadata?.tags ?? [])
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
    var isEmptyJigsaw: Bool { isJigsawWorkspace && jigsawScene == nil }
    var templateFieldsShown = false {
        didSet { if oldValue, !templateFieldsShown { individual.close() } }
    }
    var isLocalWorkspace: Bool { if case .document = role { false } else { true } }
    var issues: IssueLog { application.issues }
    var catalog: DocumentCatalog { application.catalog }
    @ObservationIgnored let dialogs: WindowDialogs
    private(set) var documentName: String?
    var title: String { documentName.map { $0 + " — Structura" } ?? "Structura" }
    var status = "Open a world or structure"
    let dataWork = DataEditorWork()
    let crashReport = CrashReportReview()
    private var opening: DocumentOpenRequest?
    var openingStage: String? { opening?.stage }
    var openingName: String { opening?.name ?? "" }
    var openingFailure: DocumentOpenFailure? { opening?.failure }
    var openingOverWorkspace: DocumentSession? {
        let root = applicationRoot
        guard let request = root.opening, request.displayedOver == ObjectIdentifier(self), request.stage != nil || request.failure != nil else { return nil }
        return root
    }
    var displayedOpeningStage: String? { openingStage ?? openingOverWorkspace?.openingStage }
    var openedWorld: URL? {
        guard let source = workspace?.source, source.structure == nil else { return nil }
        return source.profileWorld ?? source.world
    }
    private(set) var terrainLoading: LoadingProgress?
    private(set) var terrainDetails = ""
    var loading: LoadingProgress? { opening?.loading }
    private(set) var destination = WorkspaceDestination.scene
    var replacementShown = false
    var pasteOptionsShown = false
    var pasteOptionsSource = PasteOptionsSource.placement
    @ObservationIgnored var pasteOptionsID = UUID()
    private(set) var lastSceneTool = PointerTool.select
    private(set) var workspaceRevision: UInt64 = 0
    var searchFocusRequest: UInt64 = 0
    @ObservationIgnored var searchNavigationID: UUID?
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
    var hoverBlock: BlockPosition? { inspection.block }
    var entityShapes: EntityShapeCache? { workspace?.entityShapes }
    var hoverBox: OutlineBox? { inspection.outline }
    private var workspaceSheet: WorkspaceSheet?
    var fileDiscoveryKind: RecentDocument.Kind = .world
    var sheet: WorkspaceSheet? {
        get { exit.confirmationShown && workshop.documentForPresentation === self ? .exit : workspaceSheet }
        set { workspaceSheet = newValue }
    }
    @ObservationIgnored var sceneViewportSize = CGSize(width: 1040, height: 650)
    let framing = LatestTask()
    let instanceNavigation = LatestTask()
    var framingMessage: String?
    var lightingShown = false
    var jigsawSettingsShown = false
    private(set) var sidePanelsShown = true
    var scenePanelWidth: CGFloat { 0 }
    var sceneOverlayFrames: [String: CGRect] = [:]
    var sceneOverlayExclusions: [CGRect] { sceneOverlayFrames.keys.sorted().compactMap { sceneOverlayFrames[$0] } }
    var nativeToolAnchors: [String: CGFloat]?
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
    @ObservationIgnored private var framedZoom: FramedZoom?

    private struct FramedZoom {
        let point: SIMD3<Double>
        let target: SelectionInspectorTarget
        let previewGeneration: UInt64
        var camera: CameraPresentation
    }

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
    var jigsawEmptyDocument: DocumentSession?
    var isolationCamera: FlightCamera?
    private let cache: TerrainCache?
    private let setup: WorkPool
    private let diagnostics: PerformanceDiagnostics
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var documentGeneration: Int?
    @ObservationIgnored private var retirement: Task<Void, Never>?
    @ObservationIgnored private var openedAt = 0.0
    @ObservationIgnored private var lastWorkspaceObservation = 0.0
    @ObservationIgnored private var terrainRequests = TerrainRequestGate()
    @ObservationIgnored private var terrainActive = true
    @ObservationIgnored let terrainDemand = LatestTask()
    private var clipboardID: UUID?
    @ObservationIgnored private var clipboardCopyRequest: UUID?

    init(
        options: LaunchOptions, preferences: WorkspacePreferences = WorkspacePreferences(), issues: IssueLog? = nil,
        dialogs: WindowDialogs = WindowDialogs(), players: PlayerSession? = nil, application: AppSession? = nil, role: DocumentRole = .document,
        setup: WorkPool? = nil
    ) {
        let application = application ?? AppSession(options: options, preferences: preferences, issues: issues)
        self.application = application
        self.role = role
        self.preferences = application.preferences
        self.dialogs = dialogs
        self.setup = setup ?? WorkPool(name: "World setup", count: 1)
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
            if !change.acceptedForSave { await updatePlayerDisplay(change.player) }
        }
        if application.document == nil { application.document = self }

    }

    func chooseShortcut(_ url: URL, available: Bool = true, kind: DocumentOpening.InputKind = .automatic) {
        guard self === applicationRoot else {
            applicationRoot.chooseShortcut(url, available: available, kind: kind)
            return
        }
        guard available, FileManager.default.fileExists(atPath: url.path) else {
            chooseWorld(replacing: url)
            return
        }
        Task {
            if kind == .world {
                await openWorld(url)
                return
            }
            if await confirmClose(replacing: true) {
                workshop.returnToDocument()
                open(url)
            }
        }
    }

    func openRecent(_ entry: RecentDocument) {
        let path = entry.url.standardizedFileURL.path
        switch entry.kind {
        case .world:
            if applicationRoot.openedWorld?.standardizedFileURL.path == path {
                showWorldWorkspace()
            } else {
                chooseShortcut(entry.url, kind: .world)
            }
        case .structure:
            if let room = applicationRoot.isolatedDocument, room.editing?.structure?.file.standardizedFileURL.path == path {
                showIsolate()
            } else {
                workshop.openStructureFile(entry.url)
            }
        case .jigsaw:
            if application.jigsaw.file?.standardizedFileURL.path == path {
                if !workshop.isJigsawRoom { showJigsaw() }
            } else {
                runJigsawCommand { try await self.openJigsawFileNow(entry.url) }
            }
        }
    }

    func retryOpening() {
        opening?.retry { [weak self] in
            guard let self else { return false }
            if case .structure = openingFailure?.recovery { return true }
            return await confirmClose(replacing: true)
        }
    }

    func browseOpening(_ failureID: UUID) {
        guard openingStage == nil, let failure = openingFailure, failure.id == failureID else { return }
        switch failure.recovery {
        case .document(let missing): chooseWorld(replacing: missing)
        case .structure:
            if workshop.documentForPresentation === self { workshop.openFile() }
        }
    }

    func presentOpeningFailure(_ failure: DocumentOpenFailure) {
        guard !closing, displayedOpeningStage == nil else { return }
        openingOverWorkspace?.dismissOpeningFailure()
        opening?.dismissFailure()
        opening = DocumentOpenRequest(failure: failure)
    }

    func dismissOpeningFailure() { opening?.dismissFailure() }

    func toggleSidePanels() {
        guard canNavigateWorkspace, !maps.shown else { return }
        freezePointerInput()
        sidePanelsShown.toggle()
        if !sidePanelsShown { focusScene?() }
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
        preparedStructure: StructureSource? = nil, replacingRecentWorld: URL? = nil, kind: DocumentOpening.InputKind = .automatic
    ) {
        guard !closing, !exit.busy, !application.resourcesChanging else { return }
        if kind == .automatic, preparedStructure == nil, ["structurajigsaw", "zip"].contains(input.pathExtension.lowercased()),
            !WorldDirectory.isDirectory(input)
        {
            applicationRoot.openJigsawFile(input)
            return
        }
        let activity = issues.beginActivity(command: "Open", screen: "Open", revision: editing?.documentRevision)
        let world = WorldDirectory.resolvingLevelFile(input)
        let clipboard = application.clipboard
        let previousOpening = opening?.cancel()
        if let loading, loading.finish(.cancelled) { issues.loading(loading) }
        generation += 1
        workspaceRevision &+= 1
        let ticket = generation
        let retirement = retirement
        status = "Reading world and textures…"
        details = ""
        let coveredWorkspace = kind == .world ? workshop.activeEditor : nil
        coveredWorkspace?.releaseInput(preservingPreview: true)
        let request = DocumentOpenRequest(name: world.lastPathComponent, displayedOver: coveredWorkspace.map(ObjectIdentifier.init))
        opening = request
        let loading = request.loading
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
                    try await WorkspaceSave.Target(editing: current, players: players).waitForEdits()
                    guard ticket == generation, !Task.isCancelled, self.editing === current else { return }
                }
                let opened = try await DocumentContent.open(
                    world, region: region, paletteIndex: paletteIndex, structure: preparedStructure, kind: kind, using: setup)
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
                    publish: { [weak self] materialID, update in
                        guard let self, self.documentGeneration == ticket, self.workspace?.materials.identity == materialID, !self.closing else { return }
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
                self.input.prefersLook = !isJigsawWorkspace
                prepared = nil
                let source = workspace.source
                let structure = source.structure
                let materials = workspace.materials
                let location = source.location
                if structure == nil { camera.speed = FlightCamera.worldSpeed }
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
                    if isIsolatedWorkspace { camera.speed = FlightCamera.isolateSpeed(for: structure.bounds) }
                    editing?.brushModel.placeBlocks = true
                    editing?.brushModel.planeY = structure.bounds.lower.y
                    if let candidate = framingCandidates(for: structure.bounds).first {
                        let center = (structure.bounds.lower.vector + structure.bounds.upper.vector + 1) / 2
                        let forward = SIMD3<Double>(camera.forward)
                        let depth = simd_dot(center - candidate.position, forward)
                        let initialDepth = simd_dot(center - location.position, forward)
                        camera.position = center + (candidate.position - center) * max(1, initialDepth / max(0.001, depth))
                        camera.position.y += options.heightOffset ?? 0
                    }
                }
                if newStructure { editing?.isNewStructure = true }
                if newStructure || isEmptyJigsaw,
                    let structure, structure.clipboard.palette.allSatisfy(\.isAir), structure.clipboard.entities?.isEmpty != false,
                    structure.clipboard.objects.isEmpty
                {
                    camera.yaw = 135
                    camera.pitch = 35
                    var center = (structure.bounds.lower.vector + structure.bounds.upper.vector) / 2 + 0.5
                    center.y = Double(structure.bounds.lower.y)
                    let distance = simd_length(SIMD3<Double>(structure.bounds.dimensions)) * 0.9 + 4
                    camera.position = center - SIMD3<Double>(camera.forward) * distance
                }
                editing?.savedStructure = { [weak self, weak editing] source in
                    guard let self, let editing, self.editing === editing, !self.closing else { return }
                    self.currentInput = source.file
                    self.documentName = source.file.lastPathComponent
                    if !self.isJigsawWorkspace { self.preferences.rememberOpened(source.file, kind: .structure) }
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
                if kind == .world {
                    workshop.resume(self, preservingWorkspace: true)
                } else if !exit.confirmationShown {
                    focusScene?()
                }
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
                issues.reportResourceWarnings(materials.resourceIssues)
                if !source.dimensionID.isEmpty, materials.atmosphere.dimensions[source.dimensionID] == nil,
                    DimensionAtmosphere.builtin(source.dimensionID).sky == .unknown
                {
                    issues.report("Sky settings are unavailable for " + source.dimensionID + ". A neutral background is shown.")
                }
                if structure == nil {
                    preferences.rememberOpened(source.profileWorld ?? source.world, kind: .world, replacing: replacingRecentWorld)
                    catalog.refreshWorlds()
                } else if !isIsolatedWorkspace, !newStructure, let structure {
                    preferences.rememberOpened(structure.file, kind: .structure)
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
                    name: world.lastPathComponent, error: error, recovery: .document(replacingRecentWorld: replacingRecentWorld),
                    retry: { [weak self] in
                        self?.open(
                            input, region: region, paletteIndex: paletteIndex, preparedMaterials: preparedMaterials, newStructure: newStructure,
                            preparedStructure: preparedStructure, replacingRecentWorld: replacingRecentWorld, kind: kind)
                    })
                request.fail(failure)
                details = failure.message
                issues.report("Unable to open \(world.lastPathComponent): \(error.localizedDescription)")
                if let editing {
                    editing.statusModel.fileMessage =
                        "Unable to open \(world.lastPathComponent) · Still editing \(title.replacingOccurrences(of: " — Structura",with: ""))"
                }
                if let choice = error as? LitematicFormat.RegionChoiceRequired {
                    if let name = await chooseLitematicRegion(choice), ticket == generation, !closing, !Task.isCancelled,
                        request.failure?.id == failure.id
                    {
                        open(input, region: name, paletteIndex: paletteIndex, preparedMaterials: preparedMaterials, kind: kind)
                    }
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
    }

    func waitForOpening() async {
        while let request = opening {
            await request.waitForRetry()
            await request.wait()
            if opening === request { return }
        }
    }

    private func retireDocument() -> Task<Void, Never> {
        crashReport.reset()
        selectionActions = nil
        dataWork.cancel()
        atlas.retire()
        wiki.reset()
        lastMapWasAtlas = false
        terrainDemand.cancel()
        resetTerrainFeedback()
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

    private func chooseLitematicRegion(_ choice: LitematicFormat.RegionChoiceRequired) async -> String? {
        let alert = NSAlert()
        alert.messageText = "Choose a Litematic region"
        alert.informativeText = choice.localizedDescription
        alert.addButton(withTitle: "Open region")
        alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        picker.addItems(withTitles: choice.names)
        alert.accessoryView = picker
        alert.layout()
        let response = await dialogs.response(to: alert)
        return response == .alertFirstButtonReturn ? picker.titleOfSelectedItem : nil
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
        let plane = clipMode == .off ? nil : maps.slice
        guard isolation != nil || plane != nil else { return nil }
        let axis = BlockAxis.allCases[maps.projection.depthAxis]
        let reverse = maps.projection.reverseDepth
        let layer = clipMode == .layer
        return { p in
            guard isolation?.contains(p) != false else { return false }
            guard let plane else { return true }
            let value = p[axis]
            return layer ? value == plane : reverse ? value <= plane : value >= plane
        }
    }

    func invalidateSceneInput() {
        sceneInputRevision &+= 1
        cancelFraming()
    }

    func cancelFraming() {
        framing.cancel()
        framingMessage = nil
    }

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

    func releaseInput(preservingPreview: Bool = true) {
        let brushInProgress =
            editing?.brushModel.strokeActive == true || editing?.placement.drawingStructureStroke == true || editing?.waitsToApplyBrushPreview == true
        let previewState = preservingPreview && !brushInProgress ? editing?.previewHistoryState : nil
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
        if input.prefersLook || input.rightButtonHeld { invalidateSceneInput() }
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
            guard let url = await chooseFile(panel) else { return }
            _ = await changeResources(client: chosenClient, packs: resourcePacks.filter { $0 != url } + [url])
        }
    }

    func chooseClient() {
        guard application.clientChangeUnavailable == nil else { return }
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
        guard application.clientChangeUnavailable == nil else { return }
        _ = await changeResources(client: url, packs: resourcePacks)
    }

    func clearResourcePacks() {
        Task {
            _ = await changeResources(client: chosenClient, packs: [])
        }
    }

    @discardableResult func chooseStructureView(region: String? = nil, paletteIndex: Int = 0) -> Task<Void, Never>? {
        guard let editing, editing.structure != nil else { return nil }
        return Task {
            guard await confirmClose(replacing: true), self.editing === editing, let source = editing.structure else { return }
            open(source.file, region: region, paletteIndex: paletteIndex)
            await waitForOpening()
        }
    }

    @discardableResult func changeResources(client newClient: URL?, packs: [URL]) async -> Bool {
        guard !closing, !exit.busy, !application.resourcesChanging, options.assets == nil || newClient == chosenClient else { return false }
        let sessions = application.documentSessions
        guard !workshop.preparingEditor,
            sessions.allSatisfy({ !$0.closing && $0.openingStage == nil && $0.editing?.busy != true && $0.editing?.fileBusy != true && !$0.dataWork.accepting })
        else {
            issues.report("Finish the current document operation before changing resources", code: "resources.update")
            return false
        }
        let loading = LoadingProgress(name: "Resources", step: LoadingStep(title: "Checking resource files"))
        application.resourceUpdate = .loading(loading)
        var prepared: [(session: DocumentSession, workspace: DocumentWorkspace, generation: Int, resources: DocumentWorkspace.RenderingResources)] = []
        do {
            guard let client = application.resourceClient(using: newClient) else { throw WorldError.invalid(MinecraftClient.missing) }
            let materials = try await application.resources.load(from: client, packs: packs, using: setup) { loading.update($0) }
            let materialID = materials.identity
            for session in sessions {
                guard !session.closing else { throw CancellationError() }
                guard let workspace = session.workspace, workspace.materials.identity != materialID else { continue }
                guard let device = session.device else { throw WorldError.invalid("Metal is unavailable on this Mac") }
                let generation = session.generation
                await session.editing?.settleCurrentAction()
                let resources = try await workspace.prepareResources(
                    materials, device: device, openedAt: session.openedAt,
                    materialStore: application.renderMaterials, setup: session.setup, cache: session.cache, progress: { loading.update($0) },
                    publish: { [weak session, weak workspace] update in
                        guard let session, let workspace, !session.closing, session.workspace === workspace,
                            workspace.materials.identity == materialID
                        else { return }
                        session.show(update)
                    })
                prepared.append((session, workspace, generation, resources))
            }
            for item in prepared {
                guard await item.workspace.acceptsResources(item.resources), item.session.workspace === item.workspace,
                    item.session.generation == item.generation, !item.session.closing
                else { throw CancellationError() }
            }
            try Task.checkCancellation()
            guard !closing, !exit.busy else { throw CancellationError() }
            if options.assets == nil {
                application.chosenClient = newClient
                preferences.client = newClient
            }
            application.resourcePacks = packs
            preferences.resourcePacks = packs
            if !prepared.isEmpty { loading.update(LoadingStep(title: "Updating views", total: prepared.count)) }
            for item in prepared {
                item.session.releaseInput(preservingPreview: true)
                item.session.editing?.pauseBackgroundWork()
                item.session.terrainDemand.cancel()
            }
            for (index, item) in prepared.enumerated() {
                await item.workspace.installResources(item.resources)
                guard !item.session.closing else { continue }
                item.session.inspection.connect(item.workspace.document, materials: materials)
                item.session.environment.connect(item.workspace.document, colors: materials.biomes)
                let navigation = item.session.paletteBrowsers.mapValues(\.navigation)
                item.session.paletteBrowsers = [:]
                item.session.preparePaletteBrowsers()
                for (tab, value) in navigation { item.session.paletteBrowsers[tab]?.restoreNavigation(value) }
                item.session.resetTerrainFeedback()
                item.session.terrainRequests = TerrainRequestGate()
                item.session.updateTerrainDemand()
                item.session.updateMap(force: true)
                item.session.mapContentRevision &+= 1
                if let player = item.session.scenePlayer.displayed {
                    item.session.showPlayer(player)
                    await item.session.waitForPlayerGeometry()
                }
                loading.update(LoadingStep(title: "Updating views", completed: index + 1, total: prepared.count))
            }
            for session in sessions {
                guard !session.closing, let world = session.atlasWorld, session.sceneMaterials?.identity == materialID else { continue }
                session.atlas.updateResources(
                    world: world, client: client, packs: packs, materialFingerprint: materials.atlasFingerprint, visible: session.atlasShown)
            }
            issues.reportResourceWarnings(materials.resourceIssues)
            loading.finish(.completed)
            application.resourceUpdate = .finished(loading, error: nil)
            return true
        } catch {
            for item in prepared { await item.resources.finish() }
            if error is CancellationError {
                loading.finish(.cancelled)
                application.resourceUpdate = nil
            } else {
                loading.finish(.failed)
                application.resourceUpdate = .finished(loading, error: error.localizedDescription)
                issues.report("Resources: " + error.localizedDescription, code: "resources.update")
            }
            return false
        }
    }

    func chooseWorld(replacing missing: URL? = nil) {
        if self !== applicationRoot {
            applicationRoot.chooseWorld(replacing: missing)
            return
        }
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
        let origin = workshop.activeEditor
        Task {
            guard let url = await chooseFile(panel), workshop.activeEditor === origin else { return }
            await openWorld(url, replacing: missing)
        }
    }

    func openWorld(_ url: URL, replacing missing: URL? = nil, preparedMaterials: MaterialLibrary? = nil) async {
        let root = applicationRoot
        let origin = root.workshop.activeEditor
        guard !root.workshop.preparingEditor, await root.confirmClose(replacing: true), root.workshop.activeEditor === origin,
            !root.workshop.preparingEditor
        else { return }
        root.open(url, preparedMaterials: preparedMaterials, replacingRecentWorld: missing, kind: .world)
    }

    func chooseFile(_ panel: NSSavePanel, allowingAttachedSheet: Bool = false) async -> URL? {
        guard !closing, !exit.busy, !application.resourcesChanging, !Task.isCancelled else { return nil }
        let ticket = generation
        releaseInput(preservingPreview: true)
        let response = await dialogs.response(to: panel, allowingAttachedSheet: allowingAttachedSheet)
        guard ticket == generation, !closing, !exit.busy, !Task.isCancelled, response == .OK else { return nil }
        return dialogs.selectedFile(in: panel)
    }

    func show(_ update: StreamingStatus) {
        mapContentRevision &+= 1
        let current = Set(update.issues)
        for issue in current.subtracting(terrainIssues).sorted() {
            if issue == TerrainPacket.missingSavedLightIssue {
                issues.action(
                    "Saved world light", status: "unavailable", started: ProcessInfo.processInfo.systemUptime,
                    details: ["reason": "Saved lighting is unavailable or invalidated in some chunks. Affected surfaces use approximate working light."])
            } else if TerrainPacket.isApproximateModelLightingIssue(issue) {
                issues.reportWarning(issue, code: "world.record_notice")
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
        terrainDetails =
            update.failed == 0
            ? "\(update.readCount) reads · \(update.reuseCount) reused · \(update.missing) empty or unfinished · Radius \(TerrainRange.blocks)"
            : "\(update.failed) unavailable columns · \(update.errors.first ?? "")"
    }

    private func resetTerrainFeedback() {
        terrainLoading?.finish(.cancelled)
        terrainLoading = nil
        terrainDetails = ""
        terrainErrors = 0
        terrainMessages.removeAll()
        terrainIssues.removeAll()
        progress = 0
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
        if time - lastWorkspaceObservation > 0.2 {
            lastWorkspaceObservation = time
            issues.observeWorkspace(
                screen: editing?.isolation != nil ? "Isolate" : maps.shown ? "Map" : isWorkshop ? "Structure" : "World", revision: editing?.documentRevision)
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
        guard MapInteraction.contains(point, size: size) else { return }
        if teleport { maps.cancelPicking() }
        guard let frame = frame ?? maps.frame, maps.acceptsPicking(in: frame) else { return }
        let x = point.x / size.width
        let z = point.y / size.height
        guard frame.containsTerrain(x: x, z: z) else { return }
        let known = frame.exactPosition(x: x, z: z)
        let p = known ?? frame.position(x: x, z: z)
        mapClick(p, teleport: teleport, exact: known != nil, projection: frame.geometry?.projection ?? .top, extending: extending, geometry: frame.geometry)
    }

    func mapClick(
        _ p: BlockPosition, teleport: Bool, exact: Bool, projection: OrthographicProjection, extending: Bool = false, geometry: MapGeometry? = nil
    ) {
        guard let editing else { return }
        maps.cancelPicking()
        if maps.shown, !teleport { editing.selectionModel.picking.cancel() }
        if !exact {
            guard teleport || maps.shown else { return }
            let navigation = workspaceRevision
            maps.resolvePoint(
                p, projection: projection, geometry: geometry,
                completion: { [weak self, weak editing] result in
                    guard let self, let editing, self.editing === editing, workspaceRevision == navigation else { return }
                    switch result {
                    case .success(let point?):
                        mapClick(point, teleport: teleport, exact: true, projection: projection, extending: extending)
                    case .success(nil):
                        details = "This map point has no exact blocks to select"
                    case .failure(let error):
                        details = maps.pointFailure ?? error.localizedDescription
                        if MapIssue(error) != nil { issues.report(details, code: "map.pick") }
                    }
                })
            return
        }
        if teleport {
            goToMapPoint(p, projection: projection)
            return
        }
        if maps.shown {
            guard prepareMapSelection(), editing.choose(p, extending: extending) else { return }
        }
        maps.marker = p
    }

    private func goToMapPoint(_ point: BlockPosition, projection: OrthographicProjection) {
        var destination = point.vector + SIMD3(0.5, 0, 0.5)
        destination[projection.depthAxis] += projection.reverseDepth ? 2 : -2
        moveCameraFromMap(to: destination, marker: point)
    }

    var canMoveCameraFromMap: Bool { canNavigateWorkspace && sheet == nil }

    func moveCameraFromMap(to position: SIMD3<Double>, marker: BlockPosition? = nil) {
        guard canMoveCameraFromMap else { return }
        switch destination {
        case .map, .atlas:
            moveCamera(to: position, updatingMap: false)
            showScene(preservingPreview: true)
        default:
            releaseInput()
            moveCamera(to: position)
        }
        if let marker { maps.marker = marker }
    }

    func selectMapEntity(_ marker: MapEntity) {
        guard let editing, !editing.busy, editing.preview == nil, !editing.brushModel.strokeActive else { return }
        guard prepareMapSelection() else { return }
        maps.cancelPicking()
        maps.marker = nil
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
        if let input, input.targetsEntities { ray?.entityFilter = { input.targetsEntity($0) } }
        inspection.update(
            cursorMode && editing?.placement.followsCursor == false ? ray : nil,
            entities: canPickScene || input?.targetsEntities == true,
            placing: painting ? editing?.brushModel.placeBlocks : nil, planeY: editing?.buildPlaneY)
    }

    func clearHover() { inspection.clear() }

    func showWorkspace(_ destination: WorkspaceDestination, tool: PointerTool? = nil, preservingPreview: Bool = false) {
        let emptyWiki =
            editing == nil && wikiUnavailable == nil
            && (destination == .tools(.wiki) || self.destination == .tools(.wiki) && destination == .scene)
        guard canNavigateWorkspace || emptyWiki else { return }
        if commandContext == .jigsaw, destination != .scene { return }
        if isLocalWorkspace || workshop.isJigsawRoom, case .map = destination { return }
        if isLocalWorkspace || workshop.isJigsawRoom, case .atlas = destination { return }
        let historyNavigation = destination == .tools(.history) || self.destination == .tools(.history)
        let keepsPinnedPlacement = if case .map = destination { editing?.hasReadyPinnedPlacement == true } else { false }
        let keepsPreview = preservingPreview || historyNavigation || keepsPinnedPlacement
        if dataEditor?.id != destination.dataContextID {
            if dataEditor != nil || editing?.objectModel.dataInput.isDirty == true {
                if !keepsPreview || editing?.canApplyPreview != true { editing?.cancel() }
                editing?.resetBlockInspection()
                players.cancelFieldInput()
            }
        }
        if case .atlas = destination {} else { atlas.pause() }
        if !historyNavigation {
            replacementShown = false
            pasteOptionsShown = false
        }
        cancelDataPreview()
        workspaceRevision &+= 1
        if case .scene = destination {} else { palettePlacement.cancel() }
        if templateFieldsShown {
            templateFieldsShown = false
            individual.cancel()
        }
        playerData.cancel()
        releaseInput(preservingPreview: keepsPreview)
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
        case .tools(let section):
            if showsScene { editing?.restorePointerTool(.select) }
            revealSidePanels()
            if showsScene, section != .search { focusScene?() }
        case .data: revealSidePanels()
        }
    }

    @discardableResult func prepareMapSelection() -> Bool {
        guard canChangeEditorMode, let editing, editing.preview == nil, !editing.playerPreview, !editing.brushModel.strokeActive else { return false }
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
            goToObject(position + SIMD3(0, 0.9, 0), entity: scenePlayer.selectedEntity, playerID: player.id, keepingZoomTarget: true)
            return
        }
        if editing.preview == nil, let entity = editing.selectedEntity {
            goToObject(entity.position, entity: entity, keepingZoomTarget: true)
            return
        }
        let virtual = editing.virtualStructure.flatMap { value in value.origin.map { value.value.selection(at: $0) } }
        let group: EntitySelection?
        if case .entityGroup(let plan) = editing.preview {
            group = plan.after ?? plan.before
        } else {
            group = editing.preview == nil && virtual == nil ? editing.displayedGroup : nil
        }
        if let group {
            let positions = group.entities.map { SIMD2($0.position.x, $0.position.z) }
            let diameter = Double(2 * TerrainRange.blocks)
            if positions.indices.contains(where: { index in
                positions[..<index].contains { simd_length_squared(positions[index] - $0) > diameter * diameter }
            }) {
                cancelFraming()
                framingMessage = "The selected entities are too far apart to frame together."
                return
            }
        }
        guard
            let box = editing.preview?.extent ?? virtual ?? editing.displayedGroup?.bounds ?? editing.selection
                ?? (editing.structure == nil ? nil : editing.documentBounds)
                ?? editing.structure?.bounds
        else { return }
        frame(box, keepingZoomTarget: true)
    }

    private func framingCandidates(for box: BlockSelection) -> [SelectionFraming.Candidate] {
        let viewport = sceneViewportSize
        let (left, right) = framingInsets
        return SelectionFraming.candidates(
            for: box, forward: SIMD3(camera.forward),
            visibleAspect: Double(max(1, viewport.width - left - right) / max(1, viewport.height)), tangent: Double(CameraSnapshot.tangent),
            viewportAspect: Double(max(1, viewport.width) / max(1, viewport.height)), horizontalOffset: Double((left - right) / max(1, viewport.width)))
    }

    private var framingContext: CGRect? {
        guard sidePanelsShown, toolControlsShown, !hidesToolControlsInFly, toolControlsContext == activeToolControlsContext else { return nil }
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

    private var framingInsets: (left: CGFloat, right: CGFloat) {
        let width = sceneViewportSize.width
        let gap = Appearance.grid * 2
        var left = scenePanelWidth
        var right: CGFloat = 0
        if let overlay = framingSelectionOverlay {
            right = max(0, width - overlay.minX + gap)
            if let actions = sceneOverlayFrames["overlay.actions"] { left = max(left, actions.maxX + gap) }
        }
        if let context = framingContext {
            let leftSpace = context.minX - gap - left
            let rightSpace = width - right - context.maxX - gap
            if rightSpace >= leftSpace {
                left = max(left, context.maxX + gap)
            } else {
                right = max(right, width - context.minX + gap)
            }
        }
        return (left, right)
    }

    private func frame(
        _ box: BlockSelection, target: Bool = false, playerID: String? = nil, searchNavigation: SearchResultNavigation? = nil,
        keepingZoomTarget: Bool = false
    ) {
        guard let editing else { return }
        let initialCamera = cameraPresentation
        let document = editing.document
        let request = editing.selectionRequest
        let visibility = sceneFilter
        let selectionVersion = editing.selectionModel.targetVersion
        let isolation = editing.isolationMask
        let clipping = (clipMode, maps.projection, maps.slice)
        let revision = editing.documentRevision
        let playerRevision = scenePlayer.revision
        let zoomTarget =
            keepingZoomTarget && isIsolatedWorkspace && (hasSelection || editing.preview != nil)
            ? SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id) : nil
        let previewGeneration = editing.previewGeneration
        let viewport = sceneViewportSize
        let (left, right) = framingInsets
        guard viewport.width - left - right > 0 else {
            cancelFraming()
            framingMessage = "Close tool controls or hide side panels to frame the selection."
            return
        }
        let context = framingContext
        let contextID = activeToolControlsContext
        let candidates = framingCandidates(for: box)
        framingMessage = "Finding a clear view…"
        framing.start { [weak self, weak editing] ticket in
            guard let self, let editing else { return }
            @MainActor func current() -> Bool {
                let insets = framingInsets
                return framing.accepts(ticket) && self.editing === editing && editing.selectionRequest == request && cameraPresentation == initialCamera
                    && editing.selectionModel.targetVersion == selectionVersion && editing.isolationMask == isolation
                    && (zoomTarget == nil || editing.previewGeneration == previewGeneration)
                    && (clipMode, maps.projection, maps.slice) == clipping
                    && (playerID == nil || scenePlayer.revision == playerRevision && scenePlayer.selected?.id == playerID)
                    && (searchNavigation?.isCurrentResult(in: self, editing: editing) ?? true) && sceneViewportSize == viewport
                    && insets.left == left && insets.right == right && framingContext == context && activeToolControlsContext == contextID
            }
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
                guard current(), currentRevision == revision else {
                    if framing.accepts(ticket) { framingMessage = nil }
                    return
                }
                let missingTarget = isolation?.entity == nil && (captured[box.lower.column] == nil || captured[box.upper.column] == nil)
                let unavailable: String =
                    if !target {
                        "Selection is enclosed · Isolate to inspect it clearly"
                    } else if missingTarget {
                        isLocalWorkspace ? "Target geometry is unavailable" : "Target terrain is unavailable · Check coverage in Map"
                    } else {
                        isLocalWorkspace ? "No clear view of this target" : "No clear view of this target · Try Slice in Map"
                    }
                guard let result else {
                    framingMessage = unavailable
                    return
                }
                if target, !result.cameraClear || result.visibleProbes == 0 || missingTarget {
                    framingMessage = unavailable
                    return
                }
                let forward = result.camera.forward
                camera.yaw = atan2(-forward.x, forward.z) * 180 / Double.pi
                camera.pitch = asin(-forward.y) * 180 / Double.pi
                moveCamera(to: result.camera.position)
                if let zoomTarget, result.cameraClear, result.visibleProbes > 0 {
                    framedZoom = FramedZoom(
                        point: (box.lower.vector + box.upper.vector + 1) / 2,
                        target: zoomTarget, previewGeneration: previewGeneration, camera: cameraPresentation)
                } else {
                    framedZoom = nil
                }
                framingMessage = !result.cameraClear || result.visibleProbes < 5 ? unavailable : nil
            } catch is CancellationError { if framing.accepts(ticket) { framingMessage = nil } } catch {
                guard current() else {
                    if framing.accepts(ticket) { framingMessage = nil }
                    return
                }
                framingMessage = error.localizedDescription
                editing.fail(error)
            }
        }
    }

    func waitForFraming() async { await framing.wait() }

    nonisolated private static func framingColumns(_ addresses: [ColumnAddress], document: WorldDocument) async throws -> [ColumnAddress: ChunkColumn] {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: (ColumnAddress, ChunkColumn?).self) { group in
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
        guard dx.isFinite, dy.isFinite, time.isFinite, dx != 0 || dy != 0 else { return }
        cancelFraming()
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
        guard factor.isFinite, factor > 0, let center = structureViewCenter else { return }
        cancelFraming()
        if var zoom = framedZoom, let editing, zoom.camera == cameraPresentation, zoom.previewGeneration == editing.previewGeneration,
            zoom.target == SelectionInspectorTarget(editing: editing, player: scenePlayer.selected?.id)
        {
            camera.zoom(around: zoom.point, factor: factor, time: time, preservingDirection: true)
            zoom.camera = cameraPresentation
            framedZoom = zoom
        } else {
            framedZoom = nil
            camera.zoom(around: center, factor: factor, time: time)
        }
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

    @discardableResult func goToObject(
        _ point: SIMD3<Double>, entity: WorldEntity? = nil, playerID: String? = nil, searchNavigation: SearchResultNavigation? = nil,
        keepingZoomTarget: Bool = false
    ) -> Task<Void, Never>? {
        guard let cell = BlockPosition.containingIfValid(point), editing != nil else { return nil }
        sheet = nil
        freezePointerInput(preservingPreview: toolWorkspace == .search)
        startSelecting()
        var bounds = BlockSelection(cell, cell)
        if let box = entity.flatMap(EntityBounds.box), let lower = BlockPosition.containingIfValid(box.lower),
            let upper = BlockPosition.containingIfValid(box.upper - SIMD3(repeating: 0.001))
        {
            bounds = BlockSelection(lower, upper)
        }
        frame(bounds, target: true, playerID: playerID, searchNavigation: searchNavigation, keepingZoomTarget: keepingZoomTarget)
        return framing.task
    }

    @discardableResult func goToPlayer(
        _ player: PlayerData, select: Bool = false, searchNavigation: SearchResultNavigation? = nil,
        accepting: @escaping @MainActor () -> Bool = { true }
    ) -> Task<Void, Never>? {
        guard let position = player.position else { return nil }
        return goToPlayerLocation(
            PlayerDestination(position: position, dimension: player.dimension), player: player, select: select, searchNavigation: searchNavigation,
            accepting: accepting)
    }

    @discardableResult func goToPlayerLocation(
        _ location: PlayerDestination, player: PlayerData? = nil, select: Bool = false, searchNavigation: SearchResultNavigation? = nil,
        accepting: @escaping @MainActor () -> Bool = { true }
    ) -> Task<Void, Never>? {
        guard canNavigateWorkspace, accepting() else { return nil }
        sheet = nil
        if location.dimension == dimensionID {
            if !showsScene { closeDataEditor() }
            if let player {
                showPlayer(player)
                if select { return framePlayerInstance(player) }
                return goToObject(location.position + SIMD3(0, 0.9, 0), entity: ScenePlayerSession.makeEntity(player), searchNavigation: searchNavigation)
            }
            look(at: location.position + SIMD3(0, 0.9, 0))
            startLooking()
        } else if let dimension = dimensions.first(where: { $0.id == location.dimension }) {
            let request = PlayerNavigationRequest(location: location, player: player, storage: dimension.storage, editing: editing)
            let navigation = workspaceRevision
            return Task {
                guard await confirmClose(replacing: true, accepting: accepting), workspaceRevision == navigation, self.editing === request.editing, !closing
                else { return }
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
        guard !editing.playerPreview else {
            editing.statusModel.message = "Apply or cancel the current preview first"
            return
        }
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
        let input = sceneInputRevision
        playerData.start { [self] ticket in
            await players.loadIfNeeded()
            guard playerData.accepts(ticket), self.editing === editing, scenePlayer.selected?.id == player.id,
                sceneInputRevision == input, canNavigateWorkspace, players.profiles.contains(where: { $0.id == player.id && $0.world == player.world })
            else { return }
            let selected = await players.choose(player.id)
            guard selected, playerData.accepts(ticket), self.editing === editing, scenePlayer.selected?.id == player.id,
                sceneInputRevision == input, canNavigateWorkspace
            else { return }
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

    func moveCamera(to position: SIMD3<Double>, updatingMap: Bool = true) {
        pendingCameraTurn = nil
        maps.cancelPicking()
        camera.position = position
        let coordinator = coordinator
        if terrainActive, editing?.isolation == nil { Task { await coordinator?.update(position: position) } }
        if updatingMap { updateMap(force: true) }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        dataWork.retire()
        atlas.retire()
        wiki.retire()
        generation += 1
        if ownsSharedContext {
            individual.cancel()
            catalog.stop()
        }
        if !isWorkshop {
            workshop.cancelCollectionOpen()
            workshop.opening?.cancelOpening()
        }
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
        instanceNavigation.cancel()
        diagnostics.cancel()
    }

    var availableClipboard: BlockClipboard? {
        if let shared = clipboardToAdopt { return shared.value }
        return editing?.clipboard ?? application.clipboard?.value
    }

    var clipboardToAdopt: ClipboardSnapshot? {
        guard let shared = application.clipboard, clipboardID != shared.id else { return nil }
        return shared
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
        guard let editing, let shared = clipboardToAdopt else { return }
        editing.retainClipboard(shared.value)
        editing.clipboardAnchor = shared.anchor
        clipboardID = shared.id
    }

    func exportClipboard(to file: URL? = nil) {
        guard !closing, let editing, !editing.retired, !editing.busy, !editing.fileBusy else { return }
        adoptClipboard()
        let id = application.clipboard?.id
        editing.exportStructure(to: file) { [weak self, weak editing] in
            guard let self, let editing else { return false }
            return self.editing === editing && self.application.clipboard?.id == id
        }
    }

    func upgradeClipboard() {
        guard !closing, let editing, !editing.retired, !editing.busy, !editing.fileBusy else { return }
        adoptClipboard()
        let id = application.clipboard?.id
        editing.upgradeClipboard { [weak self, weak editing] in
            guard let self, let editing else { return false }
            return self.editing === editing && self.application.clipboard?.id == id
                && self.clipboardCopyRequest == self.application.clipboardRequest
        }
    }

    func confirmClose(replacing: Bool = false, accepting: @MainActor () -> Bool = { true }) async -> Bool {
        guard !closing, !exit.busy, !Task.isCancelled, accepting() else { return false }
        if isJigsawWorkspace { return true }
        guard let editing else { return true }
        let ticket = generation
        func requireCurrent() throws {
            guard ticket == generation, !closing, !exit.busy, !Task.isCancelled, self.editing === editing, accepting() else {
                throw CancellationError()
            }
        }
        do {
            let target = WorkspaceSave.Target(editing: editing, players: players)
            await dataWork.waitForAcceptance()
            try requireCurrent()
            try await target.waitForEdits()
            await players.waitForSaving()
            try requireCurrent()
        } catch is CancellationError {
            return false
        } catch {
            if (try? requireCurrent()) != nil { issues.report(error.localizedDescription) }
            return false
        }
        let state = await editing.document.status()
        let playerRevision = players.revision
        let nbtRevision = editing.objectModel.dataInput.revision
        guard (try? requireCurrent()) != nil, editing.documentRevision <= state.revision,
            editing.currentChange?.isApplying != true, !dataWork.accepting
        else { return false }
        guard state.isDirty || editing.objectModel.dataInput.isDirty || players.hasUnsavedChanges || players.hasUnacceptedInput else {
            return true
        }
        func requireConfirmedEdits() async throws {
            let revision = await editing.document.revision
            try requireCurrent()
            guard revision == state.revision, editing.currentChange?.isApplying != true, !dataWork.accepting else {
                throw WorldError.invalid("The document changed while the confirmation was open")
            }
            guard players.revision == playerRevision, !players.busy, !players.isSaving else {
                throw WorldError.invalid("Player data changed while the confirmation was open")
            }
            guard editing.objectModel.dataInput.revision == nbtRevision else {
                throw WorldError.invalid("The current data operation changed while the confirmation was open")
            }
        }
        releaseInput()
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
        guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return false }
        do {
            try await requireConfirmedEdits()
        } catch is CancellationError {
            return false
        } catch {
            issues.report(error.localizedDescription)
            return false
        }
        switch response {
        case .alertFirstButtonReturn:
            do {
                if editing.isNewStructure, state.isDirty, let window = dialogs.window {
                    guard try await WindowDialogs.waitForDismissedSheets(in: [window]) else {
                        throw WorldError.invalid("Close the current dialog before saving. Your changes are kept.")
                    }
                }
                let target = WorkspaceSave.Target(editing: editing, players: players, confirmedRevision: state.revision)
                try await WorkspaceSave.run([target], refreshView: true, beforeWriting: requireConfirmedEdits, checkCurrent: requireCurrent)
                return true
            } catch is CancellationError {
                return false
            } catch {
                guard (try? requireCurrent()) != nil else { return false }
                issues.report(error.localizedDescription)
                _ = await dialogs.response(to: NSAlert(error: error))
                return false
            }
        case .alertSecondButtonReturn:
            do {
                if !replacing {
                    try await editing.document.discardUnsavedChanges(expectedRevision: state.revision)
                    try requireCurrent()
                    try players.discardChanges(expectedRevision: playerRevision)
                    editing.objectModel.dataInput.discard()
                }
                return true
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
        if !isWorkshop { await workshop.waitForAcceptedWrites() }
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
