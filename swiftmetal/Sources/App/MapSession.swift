import Foundation
import Combine
import CoreGraphics
import simd

enum CreatureMarkers: String, CaseIterable, Sendable {
    case auto = "Auto", icons = "Icons", dots = "Dots", off = "Off"
}

@MainActor final class MapSession: ObservableObject {
    @Published var radius = 8.0
    @Published var projection: MapProjection = .top
    @Published var mode: MapMode = .surface
    @Published var pinnedCenter: SIMD3<Double>?
    @Published var slice: Int?
    @Published var colorStyle = MapColorStyle() {
        didSet {
            guard oldValue != colorStyle else { return }
            imageRenderer.update(colorStyle); storeSettings()
        }
    }
    @Published var chunkGrid = false { didSet { storeSettings() } }
    private let imageRenderer = MapImageRenderer()
    @Published var marker: BlockPosition?
    @Published var focused: MapProjection?
    @Published private(set) var frames: [MapProjection: MapFrame] = [:]
    @Published private(set) var images: [MapProjection: CGImage] = [:]
    @Published private(set) var image: CGImage?
    @Published private(set) var frame: MapFrame?
    let crossSections = [MapPlaneSession(.north),MapPlaneSession(.east)]
    private var planeObservations: [AnyCancellable] = []
    @Published private(set) var overviewFrames: [MapProjection: MapFrame] = [:]
    @Published private(set) var overviewImages: [MapProjection: CGImage] = [:]
    @Published private(set) var icons: [String: CGImage] = [:]
    private var overview: MapOverview?
    private var worldMap: WorldMap?
    private var mapCenter: ColumnAddress?
    private var mapHeight: Int?
    private var epoch: UInt64 = 0
    private var documentRevision: UInt64 = 0
    private var document: WorldDocument?
    private var structureBounds: BlockSelection?
    private var requestTask: Task<Void,Never>?
    private let scrollWork = LatestTask()
    private let picking = LatestTask()
    private let pointPool = WorkPool(name: "Map point",count: 1)
    private var worldHeight = WorldHeight.overworld
    private var cameraPosition = SIMD3<Double>.zero
    private var store: WorldStore?
    private var volumeCenter: ColumnAddress?
    private var sideVisible = false
    private let preferences: WorkspacePreferences
    private var mapTicket: UInt64 = 0
    private var miniFrame: MapFrame?
    private var miniImage: CGImage?
    private var overviewStarted = false
    private var detailResolution = 1024

    @Published var shown = false {
        didSet {
            if shown,!oldValue { mode = .surface; projection = .top; focused = .top; pinnedCenter = nil }
            else if !shown { scrollWork.cancel() }
        }
    }
    @Published var creatures: CreatureMarkers { didSet { storeSettings() } }

    init(preferences: WorkspacePreferences = WorkspacePreferences()) {
        self.preferences = preferences
        let settings = preferences.map
        radius = settings.radius; projection = settings.projection; mode = settings.mode; creatures = settings.creatures
        colorStyle = settings.colors; chunkGrid = settings.grid
        imageRenderer.update(colorStyle)
        planeObservations = crossSections.map { plane in
            plane.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        }
    }

    private func storeSettings() { preferences.map = .init(radius: radius,projection: projection,mode: mode,creatures: creatures,colors: colorStyle,grid: chunkGrid) }

    func connect(store: WorldStore,materials: MaterialLibrary,height: WorldHeight,world: URL,cache: URL?,document: WorldDocument,bounds: BlockSelection?) async {
        self.document = document
        self.store = store
        mode = .surface; projection = .top; slice = nil
        worldHeight = height
        structureBounds = bounds
        pinnedCenter = bounds.map { ($0.lower.vector+$0.upper.vector)/2 }
        let epoch = epoch
        let map = WorldMap(store: store,materials: materials,height: height,localPresentation: true) { [weak self] value in
            guard let self,self.epoch == epoch,value.revision <= self.mapTicket,value.documentRevision == self.documentRevision else { return }
            self.imageRenderer.render(value,key: .local(value.geometry?.projection ?? .top),height: self.mapHeightRange) { [weak self] frame,image,pixels in
                guard let self,self.epoch == epoch,frame.revision <= self.mapTicket,frame.documentRevision == self.documentRevision else { return }
                self.receive(frame,image: image,pixels: pixels)
            }
        }
        worldMap = map
        for plane in crossSections { plane.connect(store: store,materials: materials,height: height,document: document) }
        let overviewHeight = bounds.map { WorldHeight(minimum: $0.lower.y,height: $0.dimensions.y) } ?? height
        let overview = MapOverview(store: store,materials: materials,height: overviewHeight,world: world,cache: cache,changed: { [weak self] in
            guard let self,self.epoch == epoch else { return }
            if self.overviewStarted,let document = self.document,let overview = self.overview {
                Task { await overview.describe(view: document.snapshot()) }
            }
            self.update(position: self.cameraPosition,sideVisible: self.sideVisible,force: true)
        }) { [weak self] values in
            guard let self,self.epoch == epoch else { return }
            for value in values {
                guard value.revision == self.documentRevision,let direction = value.geometry?.projection else { continue }
                self.imageRenderer.render(value,key: .overview(direction),height: self.mapHeightRange) { [weak self] frame,image,_ in
                    guard let self,self.epoch == epoch,frame.revision == self.documentRevision else { return }
                    self.overviewFrames[direction] = frame
                    self.overviewImages[direction] = image
                    if direction == self.projection,self.restoreVisibleScale() { self.request(force: true) }
                }
            }
        }
        self.overview = overview
        await overview.useLocalPresentation()
        let view = await document.snapshot()
        await overview.enableHistory()
        await store.configureCartography(materials: materials,history: overview,view: view)
        await map.useOverview(overview)
    }

    private func receive(_ value: MapFrame,image: CGImage?,pixels: Data) {
        guard value.isComplete else { return }
        let direction = value.geometry?.projection ?? .top
        frames[direction] = value
        images[direction] = image
        let mini = !shown && direction == .top && (value.geometry?.mode ?? .surface) == .surface
        if mini { miniFrame = value; miniImage = image }
        if shown ? direction == projection : mini {
            frame = value
            self.image = image
        }
        for (key,icon) in value.icons where icons[key] == nil {
            icons[key] = PixelImage.rgba(Data(icon.pixels),width: icon.width,height: icon.height)
        }
    }

    func startOverview(near position: SIMD3<Double>,view: DocumentView) async {
        guard document != nil,view.revision >= documentRevision else { return }
        documentRevision = view.revision
        overviewStarted = true
        await overview?.describe(view: view)
    }

    func documentChanged(_ change: DocumentChange) async {
        guard change.revision >= documentRevision else { return }
        documentRevision = change.revision
        structureBounds = change.view.extent ?? change.view.initialExtent
        if let overview { await overview.store.updateCartography(view: change.view,affected: change.affected) }
        if overviewStarted {
            await overview?.describe(view: change.view)
        }
    }

    func returnToScene() {
        frame = miniFrame
        image = miniImage
        if let miniFrame { frames[.top] = miniFrame; images[.top] = miniImage }
    }

    func retire() -> Task<Void,Never> {
        epoch &+= 1
        imageRenderer.reset()
        picking.cancel()
        scrollWork.cancel()
        requestTask?.cancel()
        let planes = crossSections.map { $0.retire() }
        let map = worldMap,overview = overview
        worldMap = nil
        self.overview = nil
        overviewStarted = false
        document = nil; store = nil; volumeCenter = nil
        documentRevision = 0
        structureBounds = nil
        mapTicket &+= 1
        mapCenter = nil
        mapHeight = nil
        pinnedCenter = nil
        marker = nil
        slice = nil
        frame = nil
        image = nil
        miniFrame = nil
        miniImage = nil
        frames = [:]
        images = [:]
        overviewFrames = [:]
        overviewImages = [:]
        icons = [:]
        focused = nil
        return Task {
            await map?.finish()
            for plane in planes { await plane.value }
            await overview?.stop()
        }
    }

    func stop() async {
        epoch &+= 1
        imageRenderer.reset()
        picking.cancel()
        scrollWork.cancel()
        requestTask?.cancel()
        for plane in crossSections { await plane.finish() }
        await worldMap?.stop()

        await overview?.stop()
    }

    func finish() async {
        await worldMap?.finish()
        for plane in crossSections { await plane.finish() }
    }
    func isUpdating(_ projection: MapProjection) -> Bool {
        guard let frame = frames[projection] else { return true }
        return !frame.isComplete || (mode != .surface && frame.revision != mapTicket)
    }

    func status(_ projection: MapProjection) -> String {
        let plane = effectivePlane
        let title = mode == .surface ? "Surface" : "\(mode == .cave ? "Caves" : mode.rawValue) · \(["X","Y","Z"][projection.depthAxis]) \(plane)"
        let frame = frames[projection] ?? (mode == .surface ? overviewFrames[projection] : nil)
        if isUpdating(projection) {
            let count = frame.map { " · \($0.loaded) / \($0.total) chunks" } ?? ""
            let previous = frame.flatMap { value -> String? in
                guard let geometry = value.geometry,geometry.mode == mode,mode != .surface,geometry.plane != plane else { return nil }
                return " · Showing \(["X","Y","Z"][projection.depthAxis]) \(geometry.plane)"
            } ?? ""
            return "Loading \(title)\(count)\(previous)"
        }
        if mode != .surface,let frame,frame.depths?.contains(where: { $0 >= 0 }) == false {
            return "\(title) · \(mode == .slice ? "No blocks on this plane" : "No blocks in this area")"
        }
        return title
    }

    func exactPosition(in frame: MapFrame,x: Double,z: Double) -> BlockPosition? {
        let plane = !shown ? crossSections.first { $0.projection == frame.geometry?.projection } : nil
        guard plane.map({ $0.accepts(frame) }) ?? (frame.revision <= mapTicket),frame.documentRevision == documentRevision else { return nil }
        return frame.exactPosition(x: x,z: z)
    }

    func cancelPicking() { picking.cancel() }
    func waitForPicking() async { await picking.wait() }

    @discardableResult
    func resolvePoint(_ point: BlockPosition,projection: MapProjection,completion: @escaping @MainActor (BlockPosition?) -> Void) -> Bool {
        guard let document else { return false }
        let mode: MapMode = shown ? mode : projection == .top ? .surface : .slice
        let center = shown ? pinnedCenter ?? cameraPosition : cameraPosition
        let plane = shown ? effectivePlane : Int(floor(center[projection.depthAxis]))
        let height = structureBounds.map { WorldHeight(minimum: $0.lower.y,height: $0.dimensions.y) } ?? worldHeight
        let query = MapPointQuery(point: point,projection: projection,mode: mode,plane: plane,height: height)
        let epoch = epoch,pool = pointPool
        picking.start { [weak self] ticket in
            guard let self else { return }
            do {
                let view = await document.snapshot()
                let dependencies = view.dependencies(in: query.geometry.bounds)
                let column = try await document.column(query.geometry.bounds.lower.column)
                let result = try await pool.run { try column.flatMap { try query.resolve($0) } }
                guard await document.matches(dependencies,in: query.geometry.bounds),self.epoch == epoch,picking.accepts(ticket) else { return }
                completion(result)
            } catch {
                if self.epoch == epoch,picking.accepts(ticket) { completion(nil) }
            }
        }
        return true
    }

    func update(position: SIMD3<Double>,sideVisible: Bool,force: Bool = false) {
        cameraPosition = position
        let center = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        if volumeCenter != center {
            volumeCenter = center
            if let store { Task { await store.setCartographyCenter(center) } }
            if let overview { Task { await overview.setLocalCenter(center) } }
        }
        self.sideVisible = sideVisible
        request(force: force)
    }

    private func request(force: Bool = false) {
        guard let document else { return }
        let restored = restoreVisibleScale()
        updateSideMap(force: force)
        let structureCenter = structureBounds.map { ($0.lower.vector+$0.upper.vector)/2 }
        let position = mode == .surface ? structureCenter ?? cameraPosition : shown ? pinnedCenter ?? cameraPosition : cameraPosition
        let center = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        let height = mode == .surface ? 0 : effectivePlane
        guard force || restored || mapCenter != center || shown && mapHeight != height,let worldMap else { return }
        mapCenter = center; mapHeight = height; mapTicket += 1
        let ticket = mapTicket
        let detailed = shown
        let radius = shown ? radius : structureCenter == nil ? 6 : 8, slice = shown && mode != .surface ? effectivePlane : nil
        let projection = shown ? projection : .top,mode = shown ? mode : .surface
        storeSettings()
        requestTask?.cancel()
        let epoch = epoch
        requestTask = Task {
            let view = await document.snapshot()
            guard ticket == mapTicket,self.epoch == epoch,!Task.isCancelled else { return }
            documentRevision = max(documentRevision,view.revision)
            guard ticket == mapTicket,self.epoch == epoch,!Task.isCancelled else { return }
            if mode == .surface {
                let geometry = LocalMapGeometry.surface(at: position,height: mapHeightRange,bounds: view.extent ?? view.initialExtent ?? structureBounds)
                await worldMap.update(geometry: geometry,view: view,revision: ticket,includeMarkers: true)
            } else {
                await worldMap.update(center: center,radius: radius,slice: slice,view: view,revision: ticket,projection: projection,mode: mode,verticalCenter: Int(position.y),documentBounds: view.extent ?? view.initialExtent ?? structureBounds,position: position,detailed: detailed,resolution: detailResolution)
            }

        }
    }

    private func updateSideMap(force: Bool) {
        let height = mapHeightRange
        for plane in crossSections {
            if sideVisible {
                plane.update(MapPlaneSession.geometry(at: cameraPosition,height: height,projection: plane.projection,projects: plane.projects,span: plane.span),force: force)
            } else { plane.suspend() }
        }
    }

    var mapHeightRange: WorldHeight {
        structureBounds.map { WorldHeight(minimum: $0.lower.y,height: $0.dimensions.y) } ?? worldHeight
    }

    func projectCrossSection(_ projection: MapProjection,enabled: Bool) {
        guard let plane = crossSections.first(where: { $0.projection == projection }) else { return }
        plane.projects = enabled
        plane.update(MapPlaneSession.geometry(at: cameraPosition,height: mapHeightRange,projection: projection,projects: enabled,span: plane.span),force: true)
    }

    func zoomCrossSection(_ projection: MapProjection,factor: Double) {
        guard let plane = crossSections.first(where: { $0.projection == projection }) else { return }
        plane.zoom(factor)
    }

    func crossSectionRegion(at position: SIMD3<Double>,projection: MapProjection = .north,aspect: Double = 1) -> MapViewRegion {
        crossSections.first { $0.projection == projection }?.region(at: position,height: mapHeightRange,aspect: aspect)
            ?? MapViewRegion(center: position,span: 192,projection: projection,verticalSpan: 192*aspect)
    }

    func region(_ projection: MapProjection) -> MapViewRegion {
        let span = (radius*2+1)*16
        if projection.depthAxis != 1,mode == .slice || mode == .projection {
            let ready = frames[projection].flatMap { $0.geometry?.mode == mode ? $0 : nil }
                ?? crossSections.first { $0.projection == projection && $0.frame?.geometry?.mode == mode }?.frame
            return MapPlaneSession.region(at: pinnedCenter ?? cameraPosition,height: mapHeightRange,projection: projection,
                occupiedHeight: pinnedCenter == nil ? ready?.occupiedHeight(around: cameraPosition,span: span) : nil,span: span)
        }
        var center = pinnedCenter ?? cameraPosition
        if mode == .surface,let bounds = frames[projection]?.geometry?.bounds {
            for axis in [projection.horizontalAxis,projection.verticalAxis] {
                let lower = bounds.lower.vector[axis],upper = bounds.upper.vector[axis]+1
                center[axis] = span >= upper-lower ? (lower+upper)/2 : min(upper-span/2,max(lower+span/2,center[axis]))
            }
        }
        return MapViewRegion(center: center,span: span,projection: projection)
    }

    func maximumSpan(_ projection: MapProjection) -> Double {
        LocalMapGeometry.span
    }

    private func restoreVisibleScale() -> Bool {
        guard shown,region(projection).span > maximumSpan(projection) else { return false }
        if mode != .surface {
            radius = (maximumSpan(projection)/16-1)/2
            pinnedCenter = cameraPosition
            return true
        }
        radius = (maximumSpan(projection)/16-1)/2
        pinnedCenter = cameraPosition
        return true
    }

    func scroll(_ motion: MapScrollMotion,size: CGSize,projection: MapProjection,anchor: SIMD2<Double>) {
        guard shown,MapInteraction.valid(point: CGPoint(x: anchor.x,y: anchor.y),size: size),
              (0...1).contains(anchor.x),(0...1).contains(anchor.y) else { return }
        let region = self.region(projection)
        switch motion {
        case .pan(let pixels):
            guard pixels.x.isFinite,pixels.y.isFinite else { return }
            pinnedCenter = simd_clamp(region.panned(SIMD2(pixels.x/size.width,pixels.y/size.height)),
                SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
        case .zoom(let scale):
            guard scale.isFinite,scale > 0 else { return }
            let next = region.zoomed(by: scale,at: anchor,maximumSpan: maximumSpan(projection))
            radius = (next.span/16-1)/2
            pinnedCenter = simd_clamp(next.center,SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
        }
    }

    func pan(_ translation: CGSize,size: CGSize,frame: MapFrame? = nil,projection: MapProjection? = nil) {
        guard shown,MapInteraction.valid(point: CGPoint(x: translation.width,y: translation.height),size: size) else { return }
        let direction = projection ?? frame?.geometry?.projection ?? self.projection
        let region = self.region(direction)
        let center = region.panned(SIMD2(translation.width/size.width,translation.height/size.height))
        pinnedCenter = simd_clamp(center,SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
    }

    func centerOnCamera() { pinnedCenter = nil }

    func fitWorld() {
        guard mode == .surface else { return }
        guard let frame = frames[projection],let bounds = frame.geometry?.bounds else { return }
        pinnedCenter = frame.region.center
        let span = min(maximumSpan(projection),Double(max(bounds.dimensions[projection.horizontalAxis],bounds.dimensions[projection.verticalAxis])))
        radius = (span/16-1)/2
    }

    func zoom(_ magnification: Double,projection: MapProjection? = nil,anchor: SIMD2<Double> = SIMD2(repeating: 0.5)) {
        guard shown,magnification.isFinite,magnification > 0 else { return }
        let direction = projection ?? self.projection
        let region = self.region(direction).zoomed(by: magnification,at: anchor,maximumSpan: maximumSpan(direction))
        radius = (region.span/16-1)/2
        pinnedCenter = region.center
    }

    func focus(_ projection: MapProjection?) {
        focused = .top; self.projection = .top; mode = .surface
        frame = frames[.top]; image = images[.top]
        request()
    }

    func selectProjection(_ direction: MapProjection) {
        guard direction != .bottom,direction != projection,mode == .slice || mode == .projection else { return }
        if direction.depthAxis != projection.depthAxis { slice = nil }
        projection = direction
        focused = direction
        pinnedCenter = nil
        picking.cancel()
        request(force: true)
    }

    var effectivePlane: Int { slice ?? Int(floor(cameraPosition[projection.depthAxis])) }

    func setPlane(_ value: Int?) {
        slice = value.map { max(-30_000_000,min(30_000_000,$0)) }
        picking.cancel()
        request(force: true)
    }

    func chooseMode(_ mode: MapMode) {
        let previous = self.mode
        self.mode = mode
        if mode != .surface { pinnedCenter = cameraPosition; radius = min(radius,(maximumSpan(projection)/16-1)/2) }
        if mode == .slice || mode == .projection {
            if previous != .slice && previous != .projection {
                projection = .north
                radius = (crossSections[0].span/16-1)/2
                slice = nil
            }
            pinnedCenter = nil
        }
        else { projection = .top }
        focused = projection
        request(force: true)
    }

    func setDetailResolution(_ value: Int) {
        let value = min(1536,max(512,value))
        guard shown,value != detailResolution else { return }
        detailResolution = value
    }

    func waitUntilIdle() async {
        await scrollWork.wait()
        await overview?.waitUntilIdle()
        await overview?.waitForHistoryNotice()
        for _ in 0..<8 {
            let ticket = mapTicket
            await requestTask?.value
            await worldMap?.waitUntilIdle()
            for plane in crossSections { await plane.waitUntilIdle() }
            await imageRenderer.waitUntilIdle()
            if mapTicket == ticket { return }
        }
    }

    func surfaceStatistics() async -> (builds: Int,hits: Int,entries: Int,bytes: Int)? { await worldMap?.surfaceStatistics }

    func waitForOverview() async { await overview?.waitUntilIdle() }

}
