import AppKit
import SwiftUI
import Observation
import Metal
import QuartzCore
import simd
import UniformTypeIdentifiers
import Darwin

enum ClipMode: String, CaseIterable, Sendable {
    case off = "All",cut = "Cut",layer = "Layer"
}

@Observable @MainActor final class EditorSession {
    private(set) var editing: EditingSession?
    let issues: IssueLog
    @ObservationIgnored let dialogs: WindowDialogs
    var title = "Structura"
    var status = "Open a world or structure"
    private(set) var openingStage: String?
    private(set) var openingName = ""
    private(set) var terrainLoading: LoadingProgress?
    private(set) var loading: LoadingProgress?
    var dataEditor: DataEditorContext?
    var toolWorkspace: ToolSection?
    private(set) var worldShortcuts: [WorldShortcut] = []
    private(set) var legacyDrafts: [LegacyDraftItem] = []
    private(set) var preservedDrafts: [PreservedDraft] = []
    var details = ""
    var resourcePacks: [URL] = []
    private(set) var chosenClient: URL?
    private let installedClient = MinecraftClient.automatic()
    var client: URL? { options.assets ?? chosenClient ?? installedClient }
    @ObservationIgnored private var currentInput: URL?
    private(set) var dimensions: [WorldDimension] = []
    private(set) var dimensionID = ""
    var coordinates = ""
    var progress = 0.0
    var input = ViewportInput()
    var lookMode: Bool { input.looking }
    var cursorMode: Bool { input.cursorMode && !maps.shown && dataEditor == nil && toolWorkspace == nil }
    @ObservationIgnored var focusScene: (() -> Void)?
    @ObservationIgnored var exitConfirmed = false
    var terminateApplication: () -> Void = { Darwin._exit(0) }
    private(set) var exitBusy = false
    private(set) var exitError = ""
    @ObservationIgnored private(set) var closing = false
    var viewOptions = ViewOptions() { didSet { preferences.view = viewOptions } }
    private(set) var terrainErrors = 0
    var showsBounds = true
    let players = PlayerSession()
    let scenePlayer = ScenePlayerSession()
    let entityDrag = EntityDragSession()
    let entityTransform = EntityTransformSession()
    private let playerGeometry = LatestTask()
    let playerData = LatestTask()
    private let playerWorker = WorkPool(name: "Player models",count: 1)
    let inspection = SceneInspection()
    let environment = CameraEnvironment()
    var hoverLabel: String { inspection.label }
    var hoverBlock: BlockPosition? { inspection.block }
    var entityShapes: EntityShapeCache? { workspace?.entityShapes }
    var hoverBox: OutlineBox? { inspection.outline }
    var sheet: WorkspaceSheet?
    var clipMode = ClipMode.off
    private(set) var heightRange = -64...319
    let maps: MapSession
    @ObservationIgnored var camera = FlightCamera()
    @ObservationIgnored private var workspace: DocumentWorkspace?
    var renderer: MetalRenderer? { workspace?.renderer }
    var coordinator: TerrainCoordinator? { workspace?.coordinator }
    let device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    let options: LaunchOptions
    let preferences: WorkspacePreferences
    let isWorkshop: Bool
    @ObservationIgnored weak var applicationSession: EditorSession?
    var applicationRoot: EditorSession { applicationSession ?? self }
    var hasUnsavedDocuments: Bool {
        let root = applicationRoot
        return root.editing?.statusModel.isDirty == true || root.workshop.editor?.editing?.statusModel.isDirty == true
    }
    @ObservationIgnored lazy var workshop = StructureWorkshop(parent: self)
    private let cache: TerrainCache?
    private let setup = WorkPool(name: "World setup",count: 1)
    private let catalogFiles = WorkPool(name: "Document catalog",count: 1)
    private let shortcutsWork = LatestTask()
    private let legacyWork = LatestTask()
    private let preservedWork = LatestTask()
    private let recoveryWork = LatestTask()
    private let diagnostics: PerformanceDiagnostics
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var opening: Task<Void,Never>?
    @ObservationIgnored private var retirement: Task<Void,Never>?
    @ObservationIgnored private var startCamera = FlightCamera()
    @ObservationIgnored private var openedAt = 0.0
    @ObservationIgnored private var captured = false
    @ObservationIgnored private var finishing = false
    @ObservationIgnored private var lastHUD = 0.0
    @ObservationIgnored var captureInterface: (() -> Void)?
    @ObservationIgnored private var clipboard: BlockClipboard?
    @ObservationIgnored private var editingCheck: Task<[String: Bool],Error>?

    init(options: LaunchOptions,preferences: WorkspacePreferences = WorkspacePreferences(),issues: IssueLog? = nil,isWorkshop: Bool = false,dialogs: WindowDialogs = WindowDialogs()) {
        self.options = options
        self.isWorkshop = isWorkshop
        self.dialogs = dialogs
        self.preferences = preferences
        maps = MapSession(preferences: preferences)
        let issues = issues ?? IssueLog(directory: nil,mode: options.diagnostics)
        self.issues = issues
        diagnostics = PerformanceDiagnostics(issues: issues)
        resourcePacks = options.packs.isEmpty ? preferences.resourcePacks : options.packs
        cache = options.cacheDirectory.map { TerrainCache(directory: $0) }
        if let client = preferences.client,FileManager.default.fileExists(atPath: client.path) {
            chosenClient = client
        }
        viewOptions = preferences.view
        refreshWorldShortcuts()
        legacyWork.start { [self] ticket in
            let items = (try? await catalogFiles.run { try LegacyDraftImport.list() }) ?? []
            if legacyWork.accepts(ticket) { legacyDrafts = items }
        }
    }

    func recoverDraft(_ item: LegacyDraftItem) {
        recoveryWork.start { [self] request in
            guard await confirmClose() else { return }
            let ticket = generation
            status = "Recovering legacy draft…"
            do {
                let directory = options.draftDirectory.deletingLastPathComponent().appendingPathComponent("Recovered structures")
                let file = directory.appendingPathComponent("Recovered-"+UUID().uuidString+".nbt")
                try await catalogFiles.run {
                    try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
                    try LegacyDraftImport.recover(item.url,to: file)
                }
                guard recoveryWork.accepts(request),generation == ticket,!closing else { return }
                open(file)
            } catch {
                guard recoveryWork.accepts(request),generation == ticket,!closing else { return }
                details = error.localizedDescription; status = "Recovery failed"; issues.report("Recovery of \(item.name) failed: \(details)")
            }
        }
    }

    func refreshWorldShortcuts() {
        let recent = preferences.recentWorlds,files = catalogFiles
        shortcutsWork.start { [self] ticket in
            let worlds = (try? await files.run { WorldLocations.discover(recent: recent) }) ?? []
            if shortcutsWork.accepts(ticket) { worldShortcuts = worlds }
        }
    }

    func chooseShortcut(_ url: URL) {
        Task { if await confirmClose() { open(url) } }
    }

    func open(_ input: URL,region: String? = nil,paletteIndex: Int = 0,preparedMaterials: MaterialLibrary? = nil) {
        guard !closing,!exitBusy else { return }
        dataEditor = nil
        toolWorkspace = nil
        let world = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        currentInput = input
        clipboard = editing?.clipboard ?? clipboard
        opening?.cancel()
        recoveryWork.cancel()
        preservedWork.cancel()
        if let loading,loading.finish(.cancelled) { issues.loading(loading) }
        generation += 1
        let ticket = generation,retirement = retireDocument()
        terrainLoading = nil
        status = "Reading world and textures…"; details = ""; progress = 0
        openingName = world.lastPathComponent
        openingStage = "Reading world…"
        let loading = LoadingProgress(name: openingName,step: LoadingStep(title: "Reading world"))
        self.loading = loading
        terrainErrors = 0
        editingCheck?.cancel(); editingCheck = nil
        openedAt = CACurrentMediaTime(); captured = false; finishing = false
        releaseInput()
        self.input.prefersLook = true
        maps.shown = false
        let packs = resourcePacks
        let assets = client, device = device, timestamp = openedAt
        if options.smoke {
            Task {
                try? await Task.sleep(for: .seconds(options.duration))
                guard ticket == generation, !finishing else { return }
                await finishSmoke(error: nil)
            }
        }
        opening = Task { [self] in
            defer { if generation == ticket { openingStage = nil } }
            await retirement.value
            guard ticket == generation,!Task.isCancelled else { return }
            do {
                guard let device else { throw WorldError.invalid("Metal is unavailable on this Mac") }
                guard assets != nil || preparedMaterials != nil else { throw WorldError.invalid(MinecraftClient.missing) }
                let viewKey = DocumentDraft.view(region: region,paletteIndex: paletteIndex)
                let draft = JournalHistory(world: world,directory: options.draftDirectory,view: viewKey)
                let source = try await setup.run { try DocumentOpening(world,draft: draft,region: region,paletteIndex: paletteIndex) }
                let location = source.location,structure = source.structure
                guard ticket == generation else { return }
                openingStage = "Loading textures and models…"
                let materials: MaterialLibrary
                if let preparedMaterials { materials = preparedMaterials }
                else if let assets {
                    materials = try await setup.runCancellable { check in
                        try MaterialLibrary.load(from: assets,packs: packs) { step in
                            try check()
                            loading.update(step)
                        }
                    }
                } else { throw WorldError.invalid(MinecraftClient.missing) }
                guard ticket == generation else { return }
                openingStage = "Preparing the view…"
                loading.update(LoadingStep(title: "Preparing the view"))
                let workspace = try await DocumentWorkspace.prepare(source: source,draft: draft,materials: materials,device: device,openedAt: timestamp,
                    setup: setup,cache: cache,maps: maps,preferences: preferences,issues: issues,dialogs: dialogs,progress: { step in
                        self.openingStage = step.title+"…"
                        loading.update(step)
                    },publish: { [weak self] update in
                        guard let self,self.generation == ticket,!self.closing else { return }
                        self.show(update)
                    },changed: { [weak self] in
                        guard let self,self.generation == ticket,!self.closing else { return }
                        self.updateMap(force: true)
                        self.refreshPreserved()
                    })
                guard ticket == generation,!Task.isCancelled else { await workspace.retire().value; return }
                self.workspace = workspace
                camera.position = location.position; camera.yaw = location.yaw; camera.pitch = location.pitch
                if options.smoke && !options.editSmoke { camera.position.y += options.heightOffset ?? 48; camera.pitch = options.cameraPitch ?? 40 }
                else { camera.position.y += options.heightOffset ?? 0; camera.pitch = options.cameraPitch ?? camera.pitch }
                startCamera = camera
                title = location.name + " — Structura"
                dimensions = source.dimensions; dimensionID = source.dimensionID
                players.world = source.profileWorld
                players.draft = JournalHistory(world: source.profileWorld ?? source.world,directory: options.draftDirectory)
                let height = source.height
                heightRange = structure.map { $0.bounds.lower.y...$0.bounds.upper.y } ?? height.minimum...(height.maximum-1)
                try await workspace.connect(clipboard: clipboard)
                guard ticket == generation,!Task.isCancelled else { return }
                let editing = workspace.editing,document = workspace.document,coordinator = workspace.coordinator
                self.editing = editing
                inspection.connect(document,materials: materials)
                environment.connect(document,colors: materials.biomes)
                openingStage = nil
                focusScene?()
                refreshPreserved()
                let notices = [source.recoveryNotice,await document.restoreNotice].compactMap { $0 }
                guard ticket == generation,!Task.isCancelled else { return }
                if !notices.isEmpty { editing.statusModel.fileMessage = notices.joined(separator: "\n"); details = notices.joined(separator: " ") }
                for notice in notices { issues.report(notice) }
                if structure == nil && !options.smoke {
                    let recent = preferences.recentWorlds
                    preferences.recentWorlds = [world.path]+recent.filter { $0 != world.path }
                    refreshWorldShortcuts()
                }
                updateMap(force: true)
                status = "Loading nearby terrain…"
                loading.update(LoadingStep(title: "Nearby terrain"))
                await coordinator.update(position: camera.position)
                guard ticket == generation,!Task.isCancelled else { return }
                if options.editSmoke {
                    let address = ColumnAddress(x: Int(floor(camera.position.x/16)),z: Int(floor(camera.position.z/16)))
                    editingCheck = Task {
                        if structure != nil { return try await StructureEditingSmoke.run(editing,output: options.output) }
                        return try await EditingSmoke.run(editing,address: address)
                    }
                }
            } catch {
                guard ticket == generation,!closing else { return }
                _ = retireDocument()
                title = "Structura"
                if loading.finish(.failed) { issues.loading(loading) }
                status = "Unable to open world"; details = error.localizedDescription
                issues.report("Unable to open \(world.lastPathComponent): \(error.localizedDescription)")
                if region == nil,world.pathExtension.lowercased() == "litematic",!options.smoke {
                    await chooseLitematicRegion(world,reason: error.localizedDescription,generation: ticket)
                }
                if options.smoke { Task { await finishSmoke(error: error.localizedDescription) } }
            }
        }
    }

    func cancelOpening() {
        guard openingStage != nil else { return }
        opening?.cancel(); generation += 1
        openingStage = nil
        if let loading,loading.finish(.cancelled) { issues.loading(loading) }
        _ = retireDocument()
        currentInput = nil
        title = "Structura"
        status = "Opening cancelled"; details = ""; progress = 0
    }

    func waitForOpening() async { await opening?.value }

    private func retireDocument() -> Task<Void,Never> {
        dialogs.cancel()
        releaseInput()
        maps.cancelPicking()
        let previous = retirement,current = workspace?.retire()
        diagnostics.cancel()
        playerGeometry.cancel()
        playerData.cancel()
        inspection.connect(nil)
        environment.connect(nil)
        editing = nil; workspace = nil
        players.reset()
        entityTransform.reset()
        scenePlayer.reset()
        entityDrag.cancel()
        dimensions = []; dimensionID = ""; preservedDrafts = []
        let task = Task {
            await current?.value
            await previous?.value
        }
        retirement = task
        return task
    }

    private func chooseLitematicRegion(_ file: URL,reason: String,generation: Int) async {
        guard let names = try? await setup.run({
            guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 64 << 20 else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
            let bytes = try Data(contentsOf: file)
            guard bytes.count <= 64 << 20 else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
            return try LitematicFormat.regions(StructureFormat.decode(bytes,text: false)).map(\.name)
        }),names.count > 1,self.generation == generation,!closing,!Task.isCancelled else { return }
        let alert = NSAlert()
        alert.messageText = "Choose a Litematic region"
        alert.informativeText = reason
        alert.addButton(withTitle: "Open region"); alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0,y: 0,width: 320,height: 26))
        picker.addItems(withTitles: names); alert.accessoryView = picker
        let response = await dialogs.response(to: alert)
        guard self.generation == generation,!closing,!Task.isCancelled else { return }
        if response == .alertFirstButtonReturn,let name = picker.titleOfSelectedItem { open(file,region: name) }
    }

    var clipPlanes: (SIMD4<Float>,SIMD4<Float>) {
        guard clipMode != .off,let plane = maps.slice else { return (.zero,.zero) }
        let axis = maps.projection.depthAxis,position = camera.position[axis]
        func keep(above: Bool,of value: Double) -> SIMD4<Float> {
            var result = SIMD4<Float>.zero; result[axis] = above ? 1 : -1
            result.w = Float(position-value)*(above ? 1 : -1)
            return result
        }
        if clipMode == .layer { return (keep(above: true,of: Double(plane)),keep(above: false,of: Double(plane+1))) }
        return (maps.projection.reverseDepth ? keep(above: false,of: Double(plane+1)) : keep(above: true,of: Double(plane)),.zero)
    }

    var sceneFilter: (@Sendable (BlockPosition) -> Bool)? {
        guard clipMode != .off,let plane = maps.slice else { return nil }
        let axis = BlockAxis.allCases[maps.projection.depthAxis],reverse = maps.projection.reverseDepth,layer = clipMode == .layer
        return { p in
            let value = p[axis]
            return layer ? value == plane : reverse ? value <= plane : value >= plane
        }
    }

    func releaseInput() {
        entityDrag.cancel()
        clearHover()
        camera.keys.removeAll(); camera.inputAt = nil; input.suspend()
        editing?.cancelStroke(); editing?.placement.freezePlacement(); editing?.placement.freezeStamping()
    }

    func toggleLook() {
        camera.keys.removeAll(); camera.inputAt = nil
        input.rightButtonHeld = false
        input.prefersLook.toggle()
        if input.prefersLook { clearHover(); editing?.cancelStroke(); editing?.placement.freezePlacement(); editing?.placement.freezeStamping(); editing?.selectionModel.pickingCorner = nil }
        focusScene?()
    }

    func startSelecting() {
        camera.keys.removeAll(); camera.inputAt = nil
        input.prefersLook = false; input.rightButtonHeld = false
        focusScene?()
    }

    func startLooking() {
        clearHover(); editing?.cancelStroke(); editing?.placement.freezePlacement(); editing?.placement.freezeStamping(); editing?.selectionModel.pickingCorner = nil
        input.prefersLook = true
        focusScene?()
    }

    func chooseResourcePack() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowedContentTypes = [.zip]
        panel.directoryURL = WorldLocations.minecraftSaves.deletingLastPathComponent().appendingPathComponent("resourcepacks")
        panel.prompt = "Add pack"
        Task {
            guard let url = await chooseFile(panel),await confirmClose() else { return }
            resourcePacks.removeAll { $0 == url }; resourcePacks.append(url)
            preferences.resourcePacks = resourcePacks
            reloadInput()
        }
    }

    func chooseClient() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false
        panel.allowedContentTypes = UTType(filenameExtension: "jar").map { [$0] } ?? []
        panel.directoryURL = MinecraftClient.versions
        panel.prompt = "Use client"
        panel.message = "Choose a Minecraft Java client JAR, for example versions/\(MinecraftClient.preferredVersion)/\(MinecraftClient.preferredVersion).jar. Its textures and models are read; no game code runs."
        Task {
            guard let url = await chooseFile(panel) else { return }
            await useClient(url)
        }
    }

    func useInstalledClient() { Task { await useClient(nil) } }

    private func useClient(_ url: URL?) async {
        guard await confirmClose() else { return }
        chosenClient = url
        preferences.client = url
        reloadInput()
    }

    func clearResourcePacks() {
        Task {
            guard await confirmClose() else { return }
            resourcePacks = []; preferences.resourcePacks = []
            reloadInput()
        }
    }

    func chooseStructureView(region: String? = nil,paletteIndex: Int = 0) {
        guard let source = editing?.structure else { return }
        Task { if await confirmClose() { open(source.file,region: region,paletteIndex: paletteIndex) } }
    }

    private func reloadInput() {
        guard let world = currentInput else { return }
        open(world,region: editing?.structure?.region,paletteIndex: editing?.structure?.paletteIndex ?? 0)
    }

    func chooseWorld() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true
        panel.directoryURL = WorldLocations.minecraftSaves
        panel.prompt = "Open"
        panel.message = "Open a Java world folder, level.dat, NBT/SNBT, Sponge, Litematic, Bedrock, or legacy structure."
        Task {
            guard let url = await chooseFile(panel),await confirmClose() else { return }
            open(url)
        }
    }

    func chooseFile(_ panel: NSSavePanel) async -> URL? {
        guard !closing,!Task.isCancelled else { return nil }
        let ticket = generation
        releaseInput()
        let response = await dialogs.response(to: panel)
        guard ticket == generation,!closing,!Task.isCancelled,response == .OK else { return nil }
        return panel.url
    }

    func show(_ update: StreamingStatus) {
        if update.errors.count > terrainErrors { for error in update.errors.suffix(update.errors.count-terrainErrors).prefix(8) { issues.report("Terrain load error: \(error)") } }
        terrainErrors = update.errors.count
        progress = Double(update.loaded+update.missing)/Double(max(1,update.requested))
        if openingStage == nil {
            loading?.update(LoadingStep(title: "Nearby terrain",completed: update.loaded+update.missing,total: update.requested))
            if update.requested > 0,update.loaded+update.missing >= update.requested,update.active == 0,
               let loading,loading.finish(.completed) {
                issues.loading(loading)
                recordPerformance(at: CACurrentMediaTime())
            }
        }
        let complete = update.loaded+update.missing >= update.requested
        if !complete,update.active > 0,terrainLoading?.snapshot.outcome != nil || terrainLoading == nil {
            terrainLoading = LoadingProgress(name: "Terrain",step: LoadingStep(title: "Loading terrain",total: update.requested))
        }
        terrainLoading?.update(LoadingStep(title: "Loading terrain",completed: update.loaded+update.missing,total: update.requested))
        if complete { terrainLoading?.finish(.completed) }
        else if update.active == 0 { terrainLoading?.finish(.failed) }
        status = complete ? "Terrain ready" : update.active == 0 ? "Terrain incomplete" : "Loading terrain \(update.loaded+update.missing) / \(update.requested)"
        details = update.errors.isEmpty ? "\(update.readCount) reads · \(update.reuseCount) reused · \(update.missing) empty · Radius \(TerrainRange.blocks)" : "\(update.errors.count) load errors · \(update.errors.first ?? "")"
    }

    func tick(at time: Double, delta: Double, fast: Bool) {
        if options.smoke && renderer != nil {
            let elapsed = time-openedAt
            camera.keys = !options.editSmoke && !options.stationary && elapsed > 4 && elapsed < 7 ? [2] : []
            if !options.editSmoke && !options.stationary && elapsed > 8 && elapsed < 9 { camera.turn(dx: delta*160,dy: 0,time: time) }
            if elapsed > options.duration*0.65 && !captured, let path = options.screenshot {
                captured = true; Task { await renderer?.capture(to: path) }; captureInterface?()
            }
        }
        if !lookMode && !options.smoke { camera.keys.removeAll(); camera.inputAt = nil }
        let moved = (lookMode || options.smoke) && camera.advance(seconds: delta,time: time,fast: fast)
        if moved { maps.cancelPicking(); updateMap() }
        if moved, let coordinator { let position = camera.position; Task { await coordinator.update(position: position) } }
        if time-lastHUD > 0.2 {
            lastHUD = time
            let text = String(format: "XYZ: %.1f %.1f %.1f · %.0f blocks/s",camera.position.x,camera.position.y,camera.position.z,camera.speed)
            if coordinates != text { coordinates = text }
        }
        if workspace != nil { recordPerformance(at: time) }
    }

    func performanceReport(details: Bool = false) async throws -> Data {
        let ticket = generation
        let report = try await diagnostics.collect(workspace: workspace,source: details ? currentInput?.path : currentInput?.lastPathComponent,camera: camera.position,
                                                   opening: loading?.snapshot,saving: editing?.statusModel.saveProgress?.snapshot)
        guard ticket == generation,!closing else { throw CancellationError() }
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
        guard !closing else { return }
        let sideVisible = !maps.shown
        maps.update(position: camera.position,sideVisible: sideVisible,force: force)
    }

    func mapClick(_ point: CGPoint,size: CGSize,teleport: Bool,frame: MapFrame? = nil) {
        guard let frame = frame ?? maps.frame,MapInteraction.contains(point,size: size) else { return }
        let x = point.x/size.width,z = point.y/size.height
        let known = maps.exactPosition(in: frame,x: x,z: z)
        let p = known ?? frame.position(x: x,z: z)
        mapClick(p,teleport: teleport,exact: known != nil,projection: frame.geometry?.projection ?? .top)
    }

    func mapClick(_ p: BlockPosition,teleport: Bool,exact: Bool,projection: MapProjection) {
        maps.marker = p
        guard let editing else { return }
        maps.cancelPicking()
        if !exact,(teleport || maps.shown),maps.resolvePoint(p,projection: projection,completion: { [weak self] point in
            guard let self else { return }
            if teleport {
                goToMapPoint(point ?? p,exact: point != nil,projection: projection)
            } else if let point {
                mapClick(point,teleport: false,exact: true,projection: projection)
            } else { details = "This map point has no exact blocks to select" }
        }) { return }
        if teleport { goToMapPoint(p,exact: exact,projection: projection) }
        else if maps.shown { editing.selectMapPoint(p,exact: exact,extending: NSEvent.modifierFlags.contains(.shift)) }
    }

    private func goToMapPoint(_ point: BlockPosition,exact: Bool,projection: MapProjection) {
        var destination = point.vector+SIMD3(0.5,0,0.5)
        if exact { destination[projection.depthAxis] += projection.reverseDepth ? 2 : -2 }
        else if projection.depthAxis == 1 { destination.y = camera.position.y }
        if maps.shown { toggleMap() }
        releaseInput()
        moveCamera(to: destination)
    }

    func selectMapEntity(_ marker: MapEntity) {
        guard let editing,!editing.busy,editing.preview == nil,!editing.brushModel.strokeActive else { return }
        maps.marker = nil
        if MapMarkerLayout.same(marker.entity,scenePlayer.entity) {
            editing.brushModel.pointerTool = .select
            scenePlayer.selectDisplayed(editing: editing)
            return
        }
        scenePlayer.clear()
        editing.brushModel.pointerTool = .select
        if let entity = marker.entity { editing.selectCreature(entity) }
        else { editing.selectCreature(at: marker.position) }
    }

    func hover(_ ray: BlockRay?) {
        inspection.update(cursorMode && editing?.placement.followsCursor == false ? ray : nil,entities: editing?.brushModel.pointerTool == .select)
    }

    func clearHover() { inspection.clear() }

    private var backupTarget: (document: URL,isWorld: Bool,draft: any HistoryStore)? {
        guard let input = currentInput else { return nil }
        let document = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        let structure = editing?.structure
        let view = DocumentDraft.view(region: structure?.region,paletteIndex: structure?.paletteIndex ?? 0)
        return (document,structure == nil,JournalHistory(world: document,directory: options.draftDirectory,view: view))
    }

    func refreshPreserved() {
        guard let draft = backupTarget?.draft else { preservedDrafts = []; return }
        let files = catalogFiles,ticket = generation
        preservedWork.start { [self] request in
            let items = (try? await files.run { PreservedDrafts.list(for: draft) }) ?? []
            guard preservedWork.accepts(request),ticket == generation,!closing else { return }
            preservedDrafts = items
        }
    }

    func listBackups() async -> [WorldBackup] {
        guard let target = backupTarget else { return [] }
        return (try? await catalogFiles.run { WorldBackups.list(document: target.document,isWorld: target.isWorld,draft: target.draft) }) ?? []
    }

    func reviewBackup(_ backup: WorldBackup) async throws -> BackupReview {
        try await catalogFiles.run { try WorldBackups.review(backup) }
    }

    func restoreBackup(_ backup: WorldBackup) async -> (done: Bool,text: String) {
        guard await confirmClose() else { return (false,"Restore cancelled; nothing changed") }
        do {
            let count = try await setup.run { try WorldBackups.restore(backup) }
            reloadInput()
            return (true,"Restored \(count) files")
        } catch {
            issues.report("Restore backup failed: \(error.localizedDescription)")
            return (false,error.localizedDescription)
        }
    }

    func toggleMap() {
        guard canNavigateWorkspace else { return }
        if dataEditor != nil { closeDataEditor() }
        showWorkspace(maps.shown ? .scene : .map(nil))
    }

    func openMap(_ projection: MapProjection) {
        showWorkspace(.map(projection))
    }

    func frameSelection() {
        guard let editing else { return }
        let virtual = editing.virtualStructure.flatMap { value in value.origin.map { value.value.selection(at: $0) } }
        guard let box = editing.preview?.extent ?? virtual ?? editing.selection ?? editing.structure?.bounds else { return }
        let center = (box.lower.vector+box.upper.vector)/2+0.5
        let radius = simd_length(SIMD3<Double>(box.dimensions))/2
        moveCamera(to: center-SIMD3<Double>(camera.forward)*(radius*1.8+3))
    }

    func look(at block: BlockPosition,from projection: MapProjection) {
        var toward = SIMD3<Double>.zero
        toward[projection.depthAxis] = projection.reverseDepth ? 1 : -1
        switch projection {
        case .top: camera.pitch = 89
        case .bottom: camera.pitch = -89
        case .north: camera.pitch = 0; camera.yaw = 0
        case .south: camera.pitch = 0; camera.yaw = 180
        case .east: camera.pitch = 0; camera.yaw = 90
        case .west: camera.pitch = 0; camera.yaw = 270
        }
        moveCamera(to: block.vector+0.5+toward*12)
    }

    func look(at point: SIMD3<Double>) {
        camera.pitch = 30
        moveCamera(to: point-SIMD3<Double>(camera.forward)*8)
    }

    func goToObject(_ point: SIMD3<Double>) {
        sheet = nil
        look(at: point)
        startLooking()
    }

    func goToPlayer(_ player: PlayerData) {
        guard let position = player.position else { return }
        sheet = nil
        if player.dimension == dimensionID {
            showPlayer(player)
            look(at: position+SIMD3(0,0.9,0)); startLooking()
        } else if let dimension = dimensions.first(where: { $0.id == player.dimension }) {
            Task {
                guard await confirmClose() else { return }
                open(dimension.storage)
                await opening?.value
                guard dimensionID == player.dimension else { return }
                showPlayer(player)
                look(at: position+SIMD3(0,0.9,0)); startLooking()
            }
        } else { issues.report("The player's dimension has no saved terrain: "+player.dimension) }
    }

    func showPlayer(_ player: PlayerData) {
        guard let materials = editing?.exportMaterials,let renderer,case .compound(var data) = player.player else { return }
        data["id"] = .string("minecraft:player")
        data["CustomName"] = .string(player.name)
        guard let entity = try? WorldEntity.read(.list(type: 10,[.compound(data)])).first else { return }
        let worker = playerWorker
        playerGeometry.start { [self] ticket in
            let built = try? await worker.run { try SceneObjects.build([entity],materials: materials) }
            guard playerGeometry.accepts(ticket),!closing else { return }
            await renderer.setSceneObjects(built)
            scenePlayer.show(player,entity: entity)
        }
    }

    func waitForPlayerGeometry() async { await playerGeometry.wait() }

    func pickTarget(_ ray: BlockRay,extending: Bool) {
        guard let editing,!editing.busy,editing.brushModel.pointerTool == .select,editing.preview == nil else { return }
        if ray.additionalEntities.isEmpty { scenePlayer.clear(); editing.pick(ray,extending: extending) }
        else { scenePlayer.pick(ray,editing: editing,extending: extending) }
    }

    func clearSelection() { entityTransform.cancel(in: self); scenePlayer.clear(); editing?.clear() }

    @discardableResult func cancelGhost() -> Bool {
        if entityTransform.hasPlayerPreview { entityTransform.cancel(in: self); input.lastEscape = nil; return true }
        guard let editing,editing.preview != nil || editing.brushModel.strokeActive || editing.isStamping || editing.preparing else { return false }
        entityDrag.cancel()
        entityTransform.cancel(in: self)
        editing.cancel()
        input.lastEscape = nil
        return true
    }

    func editSelectedPlayer(tab: DataEditorTab = .fields,inventoryKey: String = "Inventory") {
        guard canNavigateWorkspace,let editing,let player = scenePlayer.selected,!players.busy else { return }
        if players.selected?.id == player.id,players.selected?.world == player.world {
            openPlayerDataEditor(tab: tab,inventoryKey: inventoryKey)
            return
        }
        playerData.start { [self] ticket in
            if !players.players.contains(where: { $0.id == player.id && $0.world == player.world }) { await players.reload() }
            guard playerData.accepts(ticket),self.editing === editing,scenePlayer.selected?.id == player.id,
                  canNavigateWorkspace,players.players.contains(where: { $0.id == player.id && $0.world == player.world }) else { return }
            if players.chosen != player.id { players.choose(player.id) }
            openPlayerDataEditor(tab: tab,inventoryKey: inventoryKey)
        }
    }

    func moveCamera(to position: SIMD3<Double>) {
        maps.cancelPicking()
        camera.position = position
        let coordinator = coordinator
        Task { await coordinator?.update(position: position) }
        updateMap(force: true)
    }

    func closeImmediately() {
        closing = true
        exitConfirmed = true
        dialogs.cancel()
        workshop.editor?.dialogs.cancel()
        releaseInput()
        opening?.cancel()
        playerData.cancel()
        workspace?.stopAcceptingChanges()
        diagnostics.cancel()
        terminateApplication()
    }

    func continueEditing() {
        if let applicationSession { applicationSession.continueEditing(); return }
        guard !exitBusy,!closing else { return }
        sheet = nil
        workshop.editor?.sheet = nil
        exitError = ""
        input.lastEscape = nil
        let active = workshop.activeEditor ?? self
        active.startLooking()
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            (self.workshop.activeEditor ?? self).focusScene?()
        }
    }

    func requestExit() {
        if let applicationSession { applicationSession.requestExit(); return }
        guard !exitBusy,!closing else { return }
        releaseInput(); editing?.cancelBackgroundWork()
        let active = workshop.activeEditor ?? self
        active.releaseInput(); active.editing?.cancelBackgroundWork(); active.sheet = .exit; exitError = ""
    }

    func quit(save: Bool) {
        if let applicationSession { applicationSession.quit(save: save); return }
        if !save {
            closeImmediately()
            return
        }
        guard !exitBusy,!closing else { return }
        exitBusy = true; exitError = ""
        Task {
            guard !closing else { return }
            do {
                await editing?.finish(persistSelection: false)
                await workshop.editor?.editing?.finish(persistSelection: false)
                try await editing?.saveAccepted(refreshView: false)
                try await workshop.editor?.editing?.saveAccepted(refreshView: false)
                guard !closing else { return }
                closeImmediately()
            } catch {
                guard !closing else { return }
                exitError = error.localizedDescription; exitBusy = false
            }
        }
    }

    func confirmClose() async -> Bool {
        guard !closing,!Task.isCancelled else { return false }
        if exitConfirmed { return true }
        guard let editing else { return true }
        let ticket = generation
        await editing.settleCurrentAction()
        let state = await editing.document.status()
        guard ticket == generation,!closing,!Task.isCancelled else { return false }
        guard state.isDirty else { return true }
        releaseInput()
        let alert = NSAlert()
        alert.messageText = "Save changes before closing?"
        alert.informativeText = "Save writes your edits. Don't Save discards unsaved changes."
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Don't Save"); alert.addButton(withTitle: "Cancel")
        let response = await dialogs.response(to: alert)
        guard ticket == generation,!closing,!Task.isCancelled,self.editing === editing else { return false }
        switch response {
        case .alertFirstButtonReturn:
            do { try await editing.saveAccepted(); return ticket == generation && !closing }
            catch {
                guard ticket == generation,!closing,!Task.isCancelled else { return false }
                issues.report(error.localizedDescription)
                _ = await dialogs.response(to: NSAlert(error: error))
                return false
            }
        case .alertSecondButtonReturn:
            do { try await editing.document.discardUnsavedChanges(expectedRevision: state.revision); return ticket == generation && !closing }
            catch { issues.report(error.localizedDescription); return false }
        default: return false
        }
    }

    func shutdown(drainRendering: Bool = true) async {
        closing = true
        dialogs.cancel()
        await workshop.editor?.shutdown(drainRendering: drainRendering)
        workspace?.stopAcceptingChanges()
        inspection.connect(nil)
        environment.connect(nil)
        diagnostics.cancel()
        playerData.cancel()
        shortcutsWork.cancel(); legacyWork.cancel(); preservedWork.cancel(); recoveryWork.cancel()
        generation += 1
        releaseInput()
        opening?.cancel()
        maps.cancelPicking()
        await coordinator?.stop()
        await maps.stop()
        if !drainRendering { await cache?.stop() }
        await opening?.value
        await retirement?.value
        editingCheck?.cancel()
        await editing?.finish(persistSelection: drainRendering)
        _ = try? await editingCheck?.value
        guard drainRendering else { return }
        await coordinator?.finish()
        await maps.finish()
        await renderer?.finish()
        await cache?.flush()
    }

    private func finishSmoke(error: String?) async {
        guard !finishing else { return }
        finishing = true
        await shutdown()
        let result = await SmokeReport.collect(options: options,renderer: renderer,coordinator: coordinator,editing: editing,editingCheck: editingCheck,cache: cache,startCamera: startCamera,camera: camera,error: error)
        var failures = result.failures
        do {
            let data = try JSONSerialization.data(withJSONObject: result.report,options: [.prettyPrinted,.sortedKeys])
            if let path = options.output { try data.write(to: path,options: .atomic) }
            else { FileHandle.standardOutput.write(data) }
        } catch {
            failures.append(error.localizedDescription)
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
        }
        exit(failures.isEmpty ? 0 : 1)
    }
}
