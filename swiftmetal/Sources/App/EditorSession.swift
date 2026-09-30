import AppKit
import SwiftUI
import Metal
import QuartzCore
import simd
import UniformTypeIdentifiers

enum ClipMode: String, CaseIterable, Sendable {
    case off = "All",cut = "Cut",layer = "Layer"
}

enum CreatureMarkers: String, CaseIterable, Sendable {
    case auto = "Auto",icons = "Icons",dots = "Dots",off = "Off"
}

@MainActor final class EditorSession: ObservableObject {
    @Published private(set) var editing: EditingSession?
    let issues: IssueLog
    @Published var title = "Structura"
    @Published var status = "Open a Minecraft world or structure to begin"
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
    @Published var lookMode = false
    @Published var largeMap = false
    @Published var viewOptions = ViewOptions() { didSet { storeViewOptions() } }
    @Published private(set) var terrainErrors = 0
    @Published var showsBounds = true
    @Published private(set) var hoverLabel = ""
    private(set) var hoverBlock: BlockPosition?
    private(set) var hoverBox: OutlineBox?
    private var hoverRay: BlockRay?
    private var hoverTask: Task<Void,Never>?
    private var hoverTicket = 0
    @Published private(set) var detailRadius: Int
    @Published private(set) var viewRadius: Int
    static let detailChoices = [128,192,256,384,512]
    static let viewChoices = [256,512,1024,1536,2048]
    @Published var sheet: WorkspaceSheet?
    @Published var clipMode = ClipMode.off
    @Published private(set) var heightRange = -64...319
    @Published var mapCreatures = CreatureMarkers(rawValue: UserDefaults.standard.string(forKey: "mapCreatures") ?? "") ?? .auto {
        didSet { if !options.smoke { UserDefaults.standard.set(mapCreatures.rawValue,forKey: "mapCreatures") } }
    }
    @Published private(set) var mapIcons: [String: CGImage] = [:]
    @Published var mapRadius = 8
    @Published var mapProjection: MapProjection = .top
    @Published var mapMode: MapMode = .surface
    @Published var mapPinnedCenter: SIMD3<Double>?
    @Published var mapSlice: Int?
    @Published var mapMarker: BlockPosition?
    @Published private(set) var mapImage: CGImage?
    @Published private(set) var mapFrame: MapFrame?
    private var worldMap: WorldMap?
    private var mapCenter: ColumnAddress?
    private var mapHeight: Int?
    private var mapTicket: UInt64 = 0
    private var teleportTask: Task<Void,Never>?
    private var teleportTicket = 0
    var camera = FlightCamera()
    private(set) var renderer: MetalRenderer?
    private(set) var coordinator: TerrainCoordinator?
    let device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()
    let options: LaunchOptions
    private let cache: TerrainCache?
    private let setup = WorkPool(name: "World setup",count: 1)
    private var generation = 0
    private var opening: Task<Void,Never>?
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
        issues = IssueLog(directory: options.smoke || testing ? nil : options.draftDirectory.deletingLastPathComponent().appendingPathComponent("Logs"))
        let defaults = UserDefaults.standard,remembered = !options.smoke && !options.distanceGiven
        detailRadius = remembered ? Self.detailChoices.first { $0 == defaults.integer(forKey: "detailRadius") } ?? options.radius : options.radius
        viewRadius = remembered ? Self.viewChoices.first { $0 == defaults.integer(forKey: "viewRadius") } ?? options.farRadius : options.farRadius
        resourcePacks = options.packs.isEmpty && !options.smoke ? (UserDefaults.standard.stringArray(forKey: "resourcePacks") ?? []).map { URL(fileURLWithPath: $0) } : options.packs
        cache = options.cacheDirectory.map { TerrainCache(directory: $0) }
        if !options.smoke,let path = UserDefaults.standard.string(forKey: "minecraftClient"),FileManager.default.fileExists(atPath: path) {
            chosenClient = URL(fileURLWithPath: path)
        }
        if !options.smoke {
            let defaults = UserDefaults.standard
            viewOptions = ViewOptions(fullbright: defaults.bool(forKey: "fullbright"),
                                      faceShading: defaults.object(forKey: "faceShading") as? Bool ?? true,
                                      ambientOcclusion: defaults.object(forKey: "ambientOcclusion") as? Bool ?? true,
                                      animatedTextures: defaults.object(forKey: "animatedTextures") as? Bool ?? true,
                                      showsCreatures: defaults.object(forKey: "showsCreatures") as? Bool ?? true,
                                      chunkColumns: defaults.bool(forKey: "chunkColumns"),sectionGrid: defaults.bool(forKey: "sectionGrid"))
            let radius = UserDefaults.standard.integer(forKey: "mapRadius")
            mapRadius = max(1,min(16,radius == 0 ? 8 : radius))
            mapProjection = MapProjection(rawValue: UserDefaults.standard.string(forKey: "mapProjection") ?? "") ?? .top
            mapMode = MapMode(rawValue: UserDefaults.standard.string(forKey: "mapMode") ?? "") ?? .surface
        }
        refreshWorldShortcuts()
        Task { legacyDrafts = (try? await setup.run { try LegacyDraftImport.list() }) ?? [] }
    }

    private func storeViewOptions() {
        guard !options.smoke else { return }
        let defaults = UserDefaults.standard
        defaults.set(viewOptions.fullbright,forKey: "fullbright")
        defaults.set(viewOptions.faceShading,forKey: "faceShading")
        defaults.set(viewOptions.ambientOcclusion,forKey: "ambientOcclusion")
        defaults.set(viewOptions.animatedTextures,forKey: "animatedTextures")
        defaults.set(viewOptions.showsCreatures,forKey: "showsCreatures")
        defaults.set(viewOptions.chunkColumns,forKey: "chunkColumns")
        defaults.set(viewOptions.sectionGrid,forKey: "sectionGrid")
    }

    func recoverDraft(_ item: LegacyDraftItem) {
        Task {
            guard await confirmClose() else { return }
            status = "Recovering legacy draft…"
            do {
                let directory = options.draftDirectory.deletingLastPathComponent().appendingPathComponent("Recovered structures")
                let file = directory.appendingPathComponent("Recovered-"+UUID().uuidString+".nbt")
                try await setup.run {
                    try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
                    try LegacyDraftImport.recover(item.url,to: file)
                }
                open(file)
            } catch { details = error.localizedDescription; status = "Recovery failed"; issues.report("Recovery of \(item.name) failed: \(details)") }
        }
    }

    func refreshWorldShortcuts() {
        let recent = UserDefaults.standard.stringArray(forKey: "recentWorlds") ?? [],setup = setup
        Task { worldShortcuts = (try? await setup.run { WorldLocations.discover(recent: recent) }) ?? [] }
    }

    func chooseShortcut(_ url: URL) {
        Task { if await confirmClose() { open(url) } }
    }

    func open(_ input: URL,region: String? = nil,paletteIndex: Int = 0) {
        let world = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        currentInput = input
        clipboard = editing?.clipboard ?? clipboard
        opening?.cancel()
        generation += 1
        let ticket = generation, previous = coordinator, previousEditing = editing, previousMap = worldMap
        renderer = nil; coordinator = nil; editing = nil; worldMap = nil; mapCenter = nil; mapImage = nil; mapFrame = nil; mapPinnedCenter = nil; mapMarker = nil
        teleportTask?.cancel(); teleportTicket += 1
        dimensions = []; dimensionID = ""
        status = "Reading world and textures…"; details = ""; progress = 0
        editingCheck?.cancel(); editingCheck = nil
        openedAt = CACurrentMediaTime(); captured = false; finishing = false
        releaseInput()
        let packs = resourcePacks
        let assets = client, device = device, radius = detailRadius, farRadius = viewRadius, timestamp = openedAt
        if options.smoke {
            Task {
                try? await Task.sleep(for: .seconds(options.duration))
                guard ticket == generation, !finishing else { return }
                await finishSmoke(error: nil)
            }
        }
        opening = Task { [self] in
            await previousEditing?.finish()
            await previous?.finish()
            await previousMap?.finish()
            do {
                guard let device else { throw WorldError.invalid("Metal is unavailable on this Mac") }
                guard let assets else { throw WorldError.invalid(MinecraftClient.missing) }
                let viewKey = DocumentDraft.view(region: region,paletteIndex: paletteIndex)
                let draft = DocumentDraft(world: world,directory: options.draftDirectory,view: viewKey)
                let (location,materials,structure,dimensions,dimensionID,recovery) = try await setup.run {
                    let recovery = try FileTransaction.recoverOrSetAside(document: world,isWorld: !StructureFormat.extensions.contains(world.pathExtension.lowercased()),draft: draft)
                    let structure = StructureFormat.extensions.contains(world.pathExtension.lowercased()) ? try StructureSource(file: world,region: region,paletteIndex: paletteIndex) : nil
                    let directory = structure == nil ? try WorldDirectory(world) : nil
                    return (try structure?.location ?? AnvilReader(world: world).location(),try MaterialLibrary.load(from: assets,packs: packs),structure,try directory?.dimensions() ?? [],directory?.dimension.id ?? "",recovery)
                }
                guard ticket == generation else { return }
                let renderer = try await setup.run { try MetalRenderer(device: device,materials: materials,openedAt: timestamp) }
                guard ticket == generation else { return }
                camera.position = location.position; camera.yaw = location.yaw; camera.pitch = location.pitch
                if options.smoke && !options.editSmoke { camera.position.y += options.heightOffset ?? 48; camera.pitch = options.cameraPitch ?? 40 }
                else { camera.position.y += options.heightOffset ?? 0; camera.pitch = options.cameraPitch ?? camera.pitch }
                startCamera = camera
                title = location.name + " — Structura"
                self.dimensions = dimensions; self.dimensionID = dimensionID
                self.renderer = renderer
                let store = WorldStore(world: world,structure: structure)
                let backing = structure.map(DocumentPersistence.structure) ?? .world(world)
                let document = WorldDocument(world: world,draft: draft,bounds: structure?.bounds,persistence: backing,sourcesChanged: { await store.refresh($0) }) { try await store.documentSource($0) }
                try await document.restore()
                guard ticket == generation else { return }
                let coordinator = TerrainCoordinator(world: world,materials: materials,renderer: renderer,radius: radius,farRadius: structure.map { Self.reach(of: $0.bounds,radius: radius) } ?? farRadius,cache: cache,store: store,documentView: await document.snapshot()) { [weak self] update in
                    guard let self, self.generation == ticket else { return }
                    self.show(update)
                }
                self.coordinator = coordinator
                let height = try await setup.run { (try? AnvilReader(world: world).growthVersion().height) ?? .overworld }
                heightRange = structure.map { $0.bounds.lower.y...$0.bounds.upper.y } ?? height.minimum...(height.maximum-1)
                mapIcons = [:]
                let worldMap = WorldMap(store: store,materials: materials,height: height) { [weak self] frame in
                    guard let self,self.generation == ticket,self.mapTicket == frame.revision else { return }
                    self.mapFrame = frame
                    self.mapImage = Self.image(frame.pixels,width: frame.imageWidth,height: frame.imageHeight)
                    for (key,icon) in frame.icons where self.mapIcons[key] == nil {
                        self.mapIcons[key] = Self.image(Data(icon.pixels),width: icon.width,height: icon.height)
                    }
                }
                self.worldMap = worldMap
                let editing = EditingSession(document: document,structure: structure,allowedStates: materials.models?.propertyValues ?? [:],showPreview: { await renderer.setPreview($0,revision: $1) }) { [weak self] change in
                    await coordinator.invalidate(change)
                    await MainActor.run {
                        self?.updateMap(force: true)
                        if self?.preservedDrafts.contains(where: { !FileManager.default.fileExists(atPath: $0.file.path) }) == true { self?.refreshPreserved() }
                    }
                }
                editing.issues = issues
                self.editing = editing
                if let structure { mapPinnedCenter = (structure.bounds.lower.vector+structure.bounds.upper.vector)/2 }
                editing.exportMaterials = materials
                editing.retainClipboard(clipboard)
                if let selection = await document.restoredSelection() ?? structure?.bounds {
                    editing.setCorner(selection.lower,second: false); editing.setCorner(selection.upper,second: true)
                }
                await editing.refreshStatus()
                refreshPreserved()
                let notices = [recovery,await document.restoreNotice].compactMap { $0 }
                if !notices.isEmpty { editing.reportFile(notices.joined(separator: "\n")); details = notices.joined(separator: " ") }
                for notice in notices { issues.report(notice) }
                if structure == nil && !options.smoke {
                    let recent = UserDefaults.standard.stringArray(forKey: "recentWorlds") ?? []
                    UserDefaults.standard.set(Array(([world.path]+recent.filter { $0 != world.path }).prefix(8)),forKey: "recentWorlds")
                    refreshWorldShortcuts()
                }
                updateMap(force: true)
                status = "Loading nearby terrain…"
                await coordinator.update(position: camera.position)
                if options.editSmoke {
                    let address = ColumnAddress(x: Int(floor(camera.position.x/16)),z: Int(floor(camera.position.z/16)))
                    editingCheck = Task {
                        if structure != nil { return try await StructureEditingSmoke.run(editing,output: options.output) }
                        return try await EditingSmoke.run(editing,address: address)
                    }
                }
            } catch {
                guard ticket == generation else { return }
                status = "Unable to open world"; details = error.localizedDescription
                issues.report("Unable to open \(world.lastPathComponent): \(error.localizedDescription)")
                if region == nil,world.pathExtension.lowercased() == "litematic",!options.smoke {
                    await chooseLitematicRegion(world,reason: error.localizedDescription)
                }
                if options.smoke { Task { await finishSmoke(error: error.localizedDescription) } }
            }
        }
    }

    private func chooseLitematicRegion(_ file: URL,reason: String) async {
        guard let names = try? await setup.run({
            let bytes = try Data(contentsOf: file)
            guard bytes.count <= 64 << 20 else { throw WorldError.invalid("Structure file exceeds 64 MiB") }
            return try LitematicFormat.regions(StructureFormat.decode(bytes,text: false)).map(\.name)
        }),names.count > 1 else { return }
        let alert = NSAlert()
        alert.messageText = "Choose a Litematic region"
        alert.informativeText = reason
        alert.addButton(withTitle: "Open region"); alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0,y: 0,width: 320,height: 26))
        picker.addItems(withTitles: names); alert.accessoryView = picker
        if alert.runModal() == .alertFirstButtonReturn,let name = picker.titleOfSelectedItem { open(file,region: name) }
    }

    var clipPlanes: (SIMD4<Float>,SIMD4<Float>) {
        guard clipMode != .off,let plane = mapSlice else { return (.zero,.zero) }
        let axis = mapProjection.depthAxis,position = camera.position[axis]
        func keep(above: Bool,of value: Double) -> SIMD4<Float> {
            var result = SIMD4<Float>.zero; result[axis] = above ? 1 : -1
            result.w = Float(position-value)*(above ? 1 : -1)
            return result
        }
        if clipMode == .layer { return (keep(above: true,of: Double(plane)),keep(above: false,of: Double(plane+1))) }
        return (mapProjection.reverseDepth ? keep(above: false,of: Double(plane+1)) : keep(above: true,of: Double(plane)),.zero)
    }

    var sceneFilter: (@Sendable (BlockPosition) -> Bool)? {
        guard clipMode != .off,let plane = mapSlice else { return nil }
        let axis = mapProjection.depthAxis,reverse = mapProjection.reverseDepth,layer = clipMode == .layer
        return { p in
            let value = [p.x,p.y,p.z][axis]
            return layer ? value == plane : reverse ? value <= plane : value >= plane
        }
    }

    static func image(_ pixels: Data,width: Int,height: Int) -> CGImage? {
        guard width > 0,height > 0,pixels.count == width*height*4,let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width,height: height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: width*4,space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),provider: provider,decode: nil,shouldInterpolate: false,intent: .defaultIntent)
    }

    func releaseInput() {
        clearHover()
        camera.keys.removeAll(); camera.looking = false; camera.inputAt = nil; lookMode = false
        editing?.cancelStroke(); editing?.freezePlacement()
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
                UserDefaults.standard.set(self.resourcePacks.map(\.path),forKey: "resourcePacks")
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
        if let url { UserDefaults.standard.set(url.path,forKey: "minecraftClient") } else { UserDefaults.standard.removeObject(forKey: "minecraftClient") }
        reloadInput()
    }

    func clearResourcePacks() {
        Task {
            guard await confirmClose() else { return }
            resourcePacks = []; UserDefaults.standard.removeObject(forKey: "resourcePacks")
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
        status = "\(update.loaded) / \(update.requested) columns · \(update.readCount) reads · \(update.reuseCount) reused"
        details = update.errors.isEmpty ? "Detail \(detailRadius) · View \(max(detailRadius,viewRadius)) · \(update.approximateTypes) model limitations" : "\(update.errors.count) load errors · \(update.errors.first ?? "")"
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
        let moved = camera.advance(seconds: delta,time: time,fast: fast)
        if moved { teleportTask?.cancel(); teleportTicket += 1; updateMap() }
        if moved, let coordinator { let position = camera.position; Task { await coordinator.update(position: position) } }
        if time-lastHUD > 0.2 {
            lastHUD = time; coordinates = String(format: "X %.1f   Y %.1f   Z %.1f   ·   %.0f blocks/s",camera.position.x,camera.position.y,camera.position.z,camera.speed)
        }
    }

    func updateMap(force: Bool = false) {
        let structureCenter = editing?.structure.map { ($0.bounds.lower.vector+$0.bounds.upper.vector)/2 }
        let position = largeMap ? mapPinnedCenter ?? camera.position : structureCenter ?? camera.position
        let center = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        let height = Int(floor(position.y/16))
        guard force || mapCenter != center || largeMap && mapHeight != height,let worldMap,let editing else { return }
        mapCenter = center; mapHeight = height; mapTicket += 1
        let ticket = mapTicket
        let detailed = largeMap
        let radius = largeMap ? mapRadius : structureCenter == nil ? 6 : 8, slice = largeMap && mapMode != .surface ? mapSlice : nil
        let projection = largeMap ? mapProjection : .top,mode = largeMap ? mapMode : .surface
        if !options.smoke {
            UserDefaults.standard.set(mapRadius,forKey: "mapRadius")
            UserDefaults.standard.set(mapProjection.rawValue,forKey: "mapProjection")
            UserDefaults.standard.set(mapMode.rawValue,forKey: "mapMode")
        }
        Task {
            let view = await editing.document.snapshot()
            guard ticket == mapTicket else { return }
            await worldMap.update(center: center,radius: radius,slice: slice,view: view,revision: ticket,projection: projection,mode: mode,verticalCenter: Int(position.y),documentBounds: view.extent ?? view.initialExtent ?? editing.structure?.bounds,position: position,detailed: detailed)
        }
    }

    func mapClick(_ point: CGPoint,size: CGSize,teleport: Bool) {
        guard let frame = mapFrame,size.width > 0,size.height > 0 else { return }
        let p = frame.position(x: point.x/size.width,z: point.y/size.height)
        mapMarker = p
        guard let editing else { return }
        guard teleport else {
            if largeMap { selectFromMap(p,exact: frame.geometry != nil,editing: editing) }
            return
        }
        teleportTask?.cancel(); teleportTicket += 1
        let ticket = teleportTicket, slice = frame.geometry == nil ? nil : p.y
        releaseInput()
        teleportTask = Task {
            do {
                guard let column = try await editing.document.column(p.column),ticket == teleportTicket,!Task.isCancelled else { return }
                let height = slice ?? column.surface(x: p.x,z: p.z).map { $0+4 } ?? 96
                camera.position = SIMD3(Double(p.x)+0.5,Double(height),Double(p.z)+0.5)
                if let geometry = frame.geometry {
                    camera.position[geometry.projection.depthAxis] += geometry.projection.reverseDepth ? 2 : -2
                }
                await coordinator?.update(position: camera.position); updateMap(force: true)
            } catch { details = error.localizedDescription; issues.report("Go to map point failed: \(details)") }
        }
    }

    func selectMapEntity(_ position: BlockPosition) {
        mapMarker = position
        editing?.selectCreature(at: position)
    }

    private func selectFromMap(_ p: BlockPosition,exact: Bool,editing: EditingSession) {
        let restart = NSEvent.modifierFlags.contains(.shift)
        guard !exact else { editing.choose(p,restart: restart); return }
        Task {
            guard let column = try? await editing.document.column(p.column),let top = column.surface(x: p.x,z: p.z) else {
                editing.reportFile("This map point has no loaded blocks to select"); return
            }
            editing.choose(BlockPosition(x: p.x,y: top,z: p.z),restart: restart)
        }
    }

    func panMap(_ translation: CGSize,size: CGSize) {
        guard largeMap,let frame = mapFrame,size.width > 0,size.height > 0 else { return }
        let pixels = SIMD2(Double(translation.width/size.width)*Double(frame.width),Double(translation.height/size.height)*Double(frame.height))
        let delta = frame.geometry?.panned(pixels) ?? SIMD3(-pixels.x,0,-pixels.y)
        var center = (mapPinnedCenter ?? camera.position)+delta
        center.x = min(29_999_000,max(-29_999_000,center.x)); center.z = min(29_999_000,max(-29_999_000,center.z))
        center.y = min(319,max(-64,center.y)); mapPinnedCenter = center
        updateMap(force: true)
    }

    func centerMap() { mapPinnedCenter = nil; updateMap(force: true) }

    func setDistance(detail: Int? = nil,view: Int? = nil) {
        detailRadius = detail ?? detailRadius
        let wanted = view ?? viewRadius
        viewRadius = wanted >= detailRadius ? wanted : Self.viewChoices.first { $0 >= detailRadius } ?? detailRadius
        if !options.smoke {
            UserDefaults.standard.set(detailRadius,forKey: "detailRadius")
            UserDefaults.standard.set(viewRadius,forKey: "viewRadius")
        }
        let coordinator = coordinator,position = camera.position,radius = detailRadius
        let far = editing?.structure.map { Self.reach(of: $0.bounds,radius: radius) } ?? viewRadius
        Task { await coordinator?.configure(radius: radius,farRadius: far,position: position) }
    }

    func hover(_ ray: BlockRay?) {
        guard let ray,editing?.followsCursor == false else { clearHover(); return }
        hoverRay = ray
        guard hoverTask == nil else { return }
        hoverTask = Task {
            defer { hoverTask = nil }
            while let ray = hoverRay,let document = self.editing?.document {
                hoverRay = nil
                let ticket = hoverTicket
                let target = try? await ray.target { try await document.column($0) }
                var column: ChunkColumn?
                if case .block(let hit) = target { column = try? await document.column(hit.position.column) }
                guard ticket == hoverTicket else { continue }
                switch target {
                case .entity(let entity):
                    hoverBlock = nil; hoverBox = EntityBounds.box(entity).map { OutlineBox(lower: $0.lower,upper: $0.upper) }
                    let p = entity.position
                    let label = String(format: "Pointing at %@ · %.1f, %.1f, %.1f",ObjectNames.label(entity),p.x,p.y,p.z)
                    if hoverLabel != label { hoverLabel = label }
                case .block(let hit):
                    let p = hit.position
                    if let state = column?.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) {
                        hoverBlock = p; hoverBox = OutlineBox(BlockSelection(p,p))
                        let label = "Pointing at \(ObjectNames.display(state.name)) · \(p.x), \(p.y), \(p.z)"
                        if hoverLabel != label { hoverLabel = label }
                    } else { clearHoverTarget() }
                case nil: clearHoverTarget()
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func clearHoverTarget() {
        hoverBlock = nil; hoverBox = nil
        if !hoverLabel.isEmpty { hoverLabel = "" }
    }

    func clearHover() {
        hoverTicket += 1; hoverRay = nil
        clearHoverTarget()
    }

    private var backupTarget: (document: URL,isWorld: Bool,draft: DocumentDraft)? {
        guard let input = currentInput else { return nil }
        let document = input.lastPathComponent == "level.dat" ? input.deletingLastPathComponent() : input
        let structure = editing?.structure
        let view = DocumentDraft.view(region: structure?.region,paletteIndex: structure?.paletteIndex ?? 0)
        return (document,structure == nil,DocumentDraft(world: document,directory: options.draftDirectory,view: view))
    }

    func refreshPreserved() {
        guard let draft = backupTarget?.draft else { preservedDrafts = []; return }
        let setup = setup
        Task { preservedDrafts = (try? await setup.run { PreservedDrafts.list(for: draft) }) ?? [] }
    }

    func listBackups() async -> [WorldBackup] {
        guard let target = backupTarget else { return [] }
        return (try? await setup.run { WorldBackups.list(document: target.document,isWorld: target.isWorld,draft: target.draft) }) ?? []
    }

    func reviewBackup(_ backup: WorldBackup) async throws -> BackupReview {
        try await setup.run { try WorldBackups.review(backup) }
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

    static func reach(of bounds: BlockSelection,radius: Int) -> Int {
        let size = bounds.dimensions
        return min(2048,max(radius,Int(Double(size.x*size.x+size.z*size.z).squareRoot())+64))
    }

    func toggleMap() {
        largeMap.toggle()
        updateMap(force: true)
    }

    func frameSelection() {
        guard let editing,let box = editing.preview?.extent ?? editing.selection ?? editing.structure?.bounds else { return }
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

    func moveCamera(to position: SIMD3<Double>) {
        teleportTask?.cancel(); teleportTicket += 1
        camera.position = position
        let coordinator = coordinator
        Task { await coordinator?.update(position: position) }
        updateMap(force: true)
    }

    func confirmClose() async -> Bool {
        guard let editing else { return true }
        await editing.finish()
        guard await editing.document.status().isDirty else { return true }
        releaseInput()
        let alert = NSAlert()
        alert.messageText = "Save changes before closing?"
        alert.informativeText = "Save updates the source document and keeps backups. Keep Draft restores these edits next time."
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Keep Draft"); alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            do { try await editing.saveAccepted(); return true }
            catch { let failure = NSAlert(error: error); failure.runModal(); return false }
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func shutdown() async {
        opening?.cancel()
        await opening?.value
        editingCheck?.cancel()
        await editing?.finish()
        _ = try? await editingCheck?.value
        await coordinator?.finish()
        teleportTask?.cancel(); await worldMap?.finish()
        await renderer?.finish()
        await cache?.flush()
    }

    private func finishSmoke(error: String?) async {
        guard !finishing else { return }
        finishing = true
        await shutdown()
        var report: [String: Any] = [:], failures: [String] = []
        if let error { failures.append(error) }
        if let editingCheck {
            do { report["editing_checks"] = try await editingCheck.value }
            catch { failures.append(error.localizedDescription) }
        }
        if let renderer {
            let data = await renderer.report()
            report.merge((try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]) { _,value in value }
        }
        if let coordinator {
            let s = await coordinator.statistics()
            failures.append(contentsOf: s.errors)
            report["detailed_radius_ready_ms"] = s.detailedReadyMilliseconds as Any? ?? NSNull()
            report["complete_radius_ms"] = s.completeRadiusMilliseconds as Any? ?? NSNull()
            report["products"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(s.products))
            report["streaming"] = ["loaded":s.loaded,"requested":s.requested,"missing":s.missing,"active":s.active,"reads":s.readCount,"reuse":s.reuseCount,"mesh_task_wall_ms_sum":s.meshMilliseconds,"store_bytes":s.cpuBytes,"errors":s.errors,"simplified_block_types":s.approximateTypes,"simplified_block_states":s.approximateStates]
        }
        if options.editSmoke, let editing {
            let state = await editing.document.status()
            if (report["document_revision"] as? UInt64 ?? 0) < state.revision || (report["pending_replacements"] as? Int ?? 0) != 0 {
                failures.append("The accepted edit has not reached the rendered scene")
            }
        }
        if let cache { report["terrain_cache"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(await cache.statistics())) }
        report["scope"] = "Native editor: cubic LOD, map, draft tools, structures and world-copy export"
        report["route"] = options.editSmoke ? "selection → preview/cancel → Fill → Undo → Redo → Copy/Move → Undo → Redo; durable draft only" : "spawn +\(options.heightOffset ?? 48)Y; pitch \(options.cameraPitch ?? 40); strafe 64 blocks/s at 4–7s; turn at 8–9s"
        if options.stationary && !options.editSmoke { report["route"] = "stationary; spawn +\(options.heightOffset ?? 48)Y; pitch \(options.cameraPitch ?? 40)" }
        report["far_radius"] = max(detailRadius,viewRadius)
        report["radius"] = detailRadius; report["duration_seconds"] = options.duration
        report["initial_camera"] = ["position": [startCamera.position.x,startCamera.position.y,startCamera.position.z],"yaw": startCamera.yaw,"pitch": startCamera.pitch]
        report["final_camera"] = [camera.position.x,camera.position.y,camera.position.z]
        if (report["terrain_frames"] as? Int ?? 0) == 0 { failures.append("No terrain frame was presented; keep the window visible and display awake") }
        if let failure = report["capture_or_gpu_error"] as? String { failures.append(failure) }
        report["fatal_error"] = failures.isEmpty ? NSNull() : failures.joined(separator: "\n") as Any
        do {
            let data = try JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys])
            if let path = options.output { try data.write(to: path,options: .atomic) }
            else { FileHandle.standardOutput.write(data) }
        } catch {
            failures.append(error.localizedDescription)
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
        }
        exit(failures.isEmpty ? 0 : 1)
    }
}
