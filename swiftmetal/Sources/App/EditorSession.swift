import AppKit
import SwiftUI
import Combine
import Metal
import QuartzCore
import simd
import UniformTypeIdentifiers
import Darwin

enum ClipMode: String, CaseIterable, Sendable {
    case off = "All",cut = "Cut",layer = "Layer"
}

@MainActor final class EditorSession: ObservableObject {
    @Published private(set) var editing: EditingSession?
    let issues: IssueLog
    @Published var title = "Structura"
    @Published var status = "Open a world or structure"
    @Published private(set) var openingStage: String?
    @Published private(set) var openingName = ""
    @Published private(set) var terrainLoading: LoadingProgress?
    @Published private(set) var loading: LoadingProgress?
    @Published var toolsShown = false
    @Published var toolTab = "Blocks"
    @Published var previewShown = false
    @Published private(set) var worldShortcuts: [WorldShortcut] = []
    @Published private(set) var legacyDrafts: [LegacyDraftItem] = []
    @Published private(set) var preservedDrafts: [PreservedDraft] = []
    @Published var details = ""
    @Published var resourcePacks: [URL] = []
    @Published private(set) var chosenClient: URL?
    private let installedClient = MinecraftClient.automatic()
    var client: URL? { options.assets ?? chosenClient ?? installedClient }
    private var currentInput: URL?
    @Published private(set) var dimensions: [WorldDimension] = []
    @Published private(set) var dimensionID = ""
    @Published var coordinates = ""
    @Published var progress = 0.0
    @Published var input = ViewportInput()
    var lookMode: Bool { input.looking }
    var cursorMode: Bool { input.cursorMode && !maps.shown }
    var focusScene: (() -> Void)?
    var exitConfirmed = false
    var terminateApplication: () -> Void = { Darwin._exit(0) }
    @Published private(set) var exitBusy = false
    @Published private(set) var exitError = ""
    private(set) var closing = false
    @Published var viewOptions = ViewOptions() { didSet { preferences.view = viewOptions } }
    @Published private(set) var terrainErrors = 0
    @Published var showsBounds = true
    let players = PlayerSession()
    private let playerGeometry = LatestTask()
    private let playerWorker = WorkPool(name: "Player models",count: 1)
    let inspection = SceneInspection()
    let environment = CameraEnvironment()
    var hoverLabel: String { inspection.label }
    var hoverBlock: BlockPosition? { inspection.block }
    var entityShapes: EntityShapeCache? { workspace?.entityShapes }
    var hoverBox: OutlineBox? { inspection.outline }
    @Published var sheet: WorkspaceSheet?
    @Published var clipMode = ClipMode.off
    @Published private(set) var heightRange = -64...319
    let maps: MapSession
    private var observations: [AnyCancellable] = []
    var camera = FlightCamera()
    @Published private var workspace: DocumentWorkspace?
    var renderer: MetalRenderer? { workspace?.renderer }
    var coordinator: TerrainCoordinator? { workspace?.coordinator }
    let device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    let options: LaunchOptions
    let preferences: WorkspacePreferences
    private let testing: Bool
    private let cache: TerrainCache?
    private let setup = WorkPool(name: "World setup",count: 1)
    private let catalogFiles = WorkPool(name: "Document catalog",count: 1)
    private let shortcutsWork = LatestTask()
    private let legacyWork = LatestTask()
    private let preservedWork = LatestTask()
    private let recoveryWork = LatestTask()
    private let diagnostics: PerformanceDiagnostics
    private var generation = 0
    private var opening: Task<Void,Never>?
    private var retirement: Task<Void,Never>?
    private var startCamera = FlightCamera()
    private var openedAt = 0.0
    private var captured = false
    private var finishing = false
    private var lastHUD = 0.0
    var captureInterface: (() -> Void)?
    private var clipboard: BlockClipboard?
    private var editingCheck: Task<[String: Bool],Error>?

    init(options: LaunchOptions) {
        self.options = options
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        self.testing = testing
        let preferences = WorkspacePreferences(defaults: options.smoke || testing ? nil : .standard)
        self.preferences = preferences
        maps = MapSession(preferences: preferences)
        issues = IssueLog(directory: options.smoke || testing ? nil : options.draftDirectory.deletingLastPathComponent().appendingPathComponent("Logs"))
        diagnostics = PerformanceDiagnostics(issues: issues)
        resourcePacks = options.packs.isEmpty ? preferences.resourcePacks : options.packs
        cache = options.cacheDirectory.map { TerrainCache(directory: $0) }
        if let client = preferences.client,FileManager.default.fileExists(atPath: client.path) {
            chosenClient = client
        }
        viewOptions = preferences.view
        observations = [maps.objectWillChange.sink { [weak self] in self?.objectWillChange.send() },
                        inspection.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }]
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

    func open(_ input: URL,region: String? = nil,paletteIndex: Int = 0) {
        guard !closing,!exitBusy else { return }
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
                guard let assets else { throw WorldError.invalid(MinecraftClient.missing) }
                let viewKey = DocumentDraft.view(region: region,paletteIndex: paletteIndex)
                let draft = DocumentDraft(world: world,directory: options.draftDirectory,view: viewKey)
                let source = try await setup.run { try DocumentOpening(world,draft: draft,region: region,paletteIndex: paletteIndex) }
                let location = source.location,structure = source.structure
                guard ticket == generation else { return }
                openingStage = "Loading textures and models…"
                let materials = try await setup.runCancellable { check in
                    try MaterialLibrary.load(from: assets,packs: packs) { step in
                        try check()
                        loading.update(step)
                    }
                }
                guard ticket == generation else { return }
                openingStage = "Preparing the view…"
                loading.update(LoadingStep(title: "Preparing the view"))
                let workspace = try await DocumentWorkspace.prepare(source: source,draft: draft,materials: materials,device: device,openedAt: timestamp,
                    setup: setup,cache: cache,maps: maps,preferences: preferences,issues: issues,progress: { step in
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
                players.world = source.structure == nil ? source.world : nil
                players.draft = DocumentDraft(world: source.world,directory: options.draftDirectory)
                let height = source.height
                heightRange = structure.map { $0.bounds.lower.y...$0.bounds.upper.y } ?? height.minimum...(height.maximum-1)
                try await workspace.connect(cache: options.cacheDirectory,clipboard: clipboard)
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
                if !notices.isEmpty { editing.reportFile(notices.joined(separator: "\n")); details = notices.joined(separator: " ") }
                for notice in notices { issues.report(notice) }
                if structure == nil && !options.smoke && !testing {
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
        releaseInput()
        maps.cancelPicking()
        let previous = retirement,current = workspace?.retire()
        diagnostics.cancel()
        inspection.connect(nil)
        environment.connect(nil)
        editing = nil; workspace = nil
        players.reset()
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
        if alert.runModal() == .alertFirstButtonReturn,let name = picker.titleOfSelectedItem { open(file,region: name) }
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
        let axis = maps.projection.depthAxis,reverse = maps.projection.reverseDepth,layer = clipMode == .layer
        return { p in
            let value = [p.x,p.y,p.z][axis]
            return layer ? value == plane : reverse ? value <= plane : value >= plane
        }
    }

    func releaseInput() {
        clearHover()
        camera.keys.removeAll(); camera.inputAt = nil; input.suspend()
        editing?.cancelStroke(); editing?.freezePlacement()
    }

    func toggleLook() {
        camera.keys.removeAll(); camera.inputAt = nil
        input.rightButtonHeld = false
        input.prefersLook.toggle()
        if input.prefersLook { clearHover(); editing?.cancelStroke(); editing?.freezePlacement(); editing?.pickingCorner = nil }
        focusScene?()
    }

    func startSelecting() {
        camera.keys.removeAll(); camera.inputAt = nil
        input.prefersLook = false; input.rightButtonHeld = false
        focusScene?()
    }

    func startLooking() {
        clearHover(); editing?.cancelStroke(); editing?.freezePlacement(); editing?.pickingCorner = nil
        input.prefersLook = true
        focusScene?()
    }

    func cancelAndLook() {
        if maps.shown { toggleMap(); return }
        if let editing {
            if editing.preview != nil || editing.strokeActive || editing.busy { editing.cancel() }
            editing.pickingCorner = nil
            editing.pointerTool = .select
        }
        startLooking()
    }

    func chooseResourcePack() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowedContentTypes = [.zip]
        panel.directoryURL = WorldLocations.minecraftSaves.deletingLastPathComponent().appendingPathComponent("resourcepacks")
        panel.prompt = "Add pack"
        panel.begin { [weak self] response in
            guard response == .OK,let url = panel.url,let self else { return }
            Task {
                guard await self.confirmClose() else { return }
                self.resourcePacks.removeAll { $0 == url }; self.resourcePacks.append(url)
                self.preferences.resourcePacks = self.resourcePacks
                self.reloadInput()
            }
        }
    }

    func chooseClient() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false
        panel.allowedContentTypes = UTType(filenameExtension: "jar").map { [$0] } ?? []
        panel.directoryURL = MinecraftClient.versions
        panel.prompt = "Use client"
        panel.message = "Choose a Minecraft Java client JAR, for example versions/\(MinecraftClient.preferredVersion)/\(MinecraftClient.preferredVersion).jar. Its textures and models are read; no game code runs."
        panel.begin { [weak self] response in
            guard response == .OK,let url = panel.url,let self else { return }
            Task { await self.useClient(url) }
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
        panel.begin { [weak self] response in
            guard response == .OK,let url = panel.url,let self else { return }
            Task { if await self.confirmClose() { self.open(url) } }
        }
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

    func performanceReport() async throws -> Data {
        let ticket = generation
        let report = try await diagnostics.collect(workspace: workspace,source: currentInput?.path,camera: camera.position,
                                                   opening: loading?.snapshot,saving: editing?.saveProgress?.snapshot)
        guard ticket == generation,!closing else { throw CancellationError() }
        return report
    }

    func copyPerformanceReport() {
        diagnostics.copy { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.performanceReport()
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

    func selectMapEntity(_ position: BlockPosition) {
        maps.marker = position
        editing?.selectCreature(at: position)
    }

    func hover(_ ray: BlockRay?) {
        inspection.update(cursorMode && editing?.followsCursor == false ? ray : nil)
    }

    func clearHover() { inspection.clear() }

    private var backupTarget: (document: URL,isWorld: Bool,draft: DocumentDraft)? {
        guard let input = currentInput else { return nil }
        let document = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        let structure = editing?.structure
        let view = DocumentDraft.view(region: structure?.region,paletteIndex: structure?.paletteIndex ?? 0)
        return (document,structure == nil,DocumentDraft(world: document,directory: options.draftDirectory,view: view))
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
        releaseInput()
        maps.shown.toggle()
        if !maps.shown { maps.returnToScene() }
        updateMap(force: true)
        if !maps.shown { focusScene?() }
    }

    func openMap(_ projection: MapProjection) {
        releaseInput()
        maps.shown = true
        maps.focus(projection)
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

    private func showPlayer(_ player: PlayerData) {
        guard let materials = editing?.exportMaterials,let renderer,case .compound(var data) = player.player else { return }
        data["id"] = .string("minecraft:player")
        data["CustomName"] = .string(player.name)
        guard let entity = try? WorldEntity.read(.list(type: 10,[.compound(data)])).first else { return }
        let worker = playerWorker
        playerGeometry.start { [self] ticket in
            let built = try? await worker.run { try SceneObjects.build([entity],materials: materials) }
            guard playerGeometry.accepts(ticket),!closing else { return }
            await renderer.setSceneObjects(built)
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
        releaseInput()
        opening?.cancel()
        workspace?.stopAcceptingChanges()
        diagnostics.cancel()
        terminateApplication()
    }

    func continueEditing() {
        guard !exitBusy,!closing else { return }
        sheet = nil
        exitError = ""
        input.lastEscape = nil
        startLooking()
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.focusScene?()
        }
    }

    func requestExit() {
        guard !exitBusy,!closing else { return }
        releaseInput(); editing?.cancelBackgroundWork(); sheet = .exit; exitError = ""
    }

    func quit(save: Bool) {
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
                try await editing?.saveAccepted(refreshView: false)
                guard !closing else { return }
                closeImmediately()
            } catch {
                guard !closing else { return }
                exitError = error.localizedDescription; exitBusy = false
            }
        }
    }

    func confirmClose() async -> Bool {
        if exitConfirmed { return true }
        guard let editing else { return true }
        let ticket = generation
        await editing.settleCurrentAction()
        let dirty = await editing.document.status().isDirty
        guard ticket == generation,!closing else { return false }
        guard dirty else { return true }
        releaseInput()
        let alert = NSAlert()
        alert.messageText = "Save changes before closing?"
        alert.informativeText = "Save writes your edits. Don't Save discards unsaved changes."
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Don't Save"); alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            do { try await editing.saveAccepted(); return ticket == generation && !closing }
            catch { let failure = NSAlert(error: error); failure.runModal(); return false }
        case .alertSecondButtonReturn:
            do { try await editing.document.discardUnsavedChanges(); return ticket == generation && !closing }
            catch { issues.report(error.localizedDescription); return false }
        default: return false
        }
    }

    func shutdown(drainRendering: Bool = true) async {
        closing = true
        workspace?.stopAcceptingChanges()
        inspection.connect(nil)
        environment.connect(nil)
        diagnostics.cancel()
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
