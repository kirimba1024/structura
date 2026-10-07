import Foundation
import Observation
import CoreGraphics
import simd

enum CreatureMarkers: String, CaseIterable, Sendable {
    case auto = "Auto", icons = "Icons", dots = "Dots", off = "Off"
}

@Observable @MainActor final class MapSession {
    var radius = 8.0
    var projection: MapProjection = .top
    var mode: MapMode = .surface
    var pinnedCenter: SIMD3<Double>?
    var slice: Int?
    var miniCenters: [MapProjection: SIMD3<Double>] = [:]
    var miniSpans: [MapProjection: Double] = [:]
    var isometricTurn = 0
    private(set) var blockFilter = MapBlockFilter()
    var creatureFamily = MapCreatureFamily.all
    var creatureIdentifier = ""
    var colorStyle = MapColorStyle() {
        didSet {
            guard oldValue != colorStyle else { return }
            imageRenderer.update(colorStyle); local.updateStyle(colorStyle); storeSettings()
        }
    }
    var chunkGrid = false { didSet { storeSettings() } }
    private let imageRenderer = MapImageRenderer()
    var marker: BlockPosition?
    var focused: MapProjection?
    private(set) var frames: [MapProjection: MapFrame] = [:]
    private(set) var images: [MapProjection: CGImage] = [:]
    private(set) var image: CGImage?
    private(set) var frame: MapFrame?
    private let local = LocalMapSession()
    var crossSections: [MapPlaneSession] { local.planes }
    private(set) var icons: [String: CGImage] = [:]
    private var overview: MapOverview?
    private var worldMap: WorldMap?
    private var mapCenter: ColumnAddress?
    private var mapHeight: Int?
    private var epoch: UInt64 = 0
    private var documentRevision: UInt64 = 0
    private var document: WorldDocument?
    private var structureBounds: BlockSelection?
    private var requestTask: Task<Void,Never>?
    private let picking = LatestTask()
    private let pointPool = WorkPool(name: "Map point",count: 1,priority: .interactive)
    private var worldHeight = WorldHeight.overworld
    private var cameraPosition = SIMD3<Double>.zero
    private var store: WorldStore?
    private var sideVisible = false
    private let preferences: WorkspacePreferences
    private var mapTicket: UInt64 = 0
    private var miniFrame: MapFrame?
    private var miniImage: CGImage?
    private var detailResolution = 1024

    var shown = false {
        didSet {
            if shown,!oldValue { focused = projection }
        }
    }
    var creatures: CreatureMarkers { didSet { storeSettings() } }

    init(preferences: WorkspacePreferences = WorkspacePreferences()) {
        self.preferences = preferences
        let settings = preferences.map
        radius = settings.radius; projection = settings.projection; mode = settings.mode; creatures = settings.creatures
        colorStyle = settings.colors; chunkGrid = settings.grid
        imageRenderer.update(colorStyle)
        local.updateStyle(colorStyle)
    }

    private func storeSettings() { preferences.map = .init(radius: radius,projection: projection,mode: mode,creatures: creatures,colors: colorStyle,grid: chunkGrid) }

    func connect(store: WorldStore,materials: MaterialLibrary,height: WorldHeight,document: WorldDocument,bounds: BlockSelection?) async {
        self.document = document
        self.store = store
        mode = .surface; projection = .top; slice = nil
        blockFilter = MapBlockFilter(); creatureFamily = .all; creatureIdentifier = ""
        worldHeight = height
        structureBounds = bounds
        pinnedCenter = bounds.map { ($0.lower.vector+$0.upper.vector)/2 }
        let epoch = epoch
        let view = await document.snapshot()
        guard self.epoch == epoch else { return }
        documentRevision = view.revision
        let projections = MapProjectionCache()
        let map = WorldMap(store: store,materials: materials,height: height,localPresentation: true,projections: projections) { [weak self] value in
            guard let self,self.epoch == epoch,value.revision <= self.mapTicket,value.documentRevision == self.documentRevision else { return }
            self.imageRenderer.render(value,key: value.geometry?.projection ?? .top,height: self.mapHeightRange) { [weak self] frame,image,pixels in
                guard let self,self.epoch == epoch,frame.revision <= self.mapTicket,frame.documentRevision == self.documentRevision else { return }
                self.receive(frame,image: image,pixels: pixels)
            }
        }
        worldMap = map
        overview = await local.connect(store: store,materials: materials,height: height,document: document,bounds: bounds,projections: projections,changed: { [weak self] in
            self?.request(force: true)
        },receive: { [weak self] value,image,pixels in
            guard let self,self.epoch == epoch,value.documentRevision == documentRevision else { return }
            miniFrame = value; miniImage = image
            if !shown { receive(value,image: image,pixels: pixels) }
        })
        if let overview { await map.useOverview(overview) }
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

    func documentChanged(_ change: DocumentChange) async {
        guard change.revision >= documentRevision else { return }
        documentRevision = change.revision
        structureBounds = change.view.extent ?? change.view.initialExtent
        if let overview { await overview.store.updateCartography(view: change.view,affected: change.affected) }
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
        requestTask?.cancel()
        let local = local.retire()
        let map = worldMap,overview = overview
        worldMap = nil
        self.overview = nil
        document = nil; store = nil
        documentRevision = 0
        structureBounds = nil
        mapTicket &+= 1
        mapCenter = nil
        mapHeight = nil
        pinnedCenter = nil
        miniCenters = [:]
        miniSpans = [:]
        marker = nil
        slice = nil
        frame = nil
        image = nil
        miniFrame = nil
        miniImage = nil
        frames = [:]
        images = [:]
        icons = [:]
        focused = nil
        return Task {
            await map?.finish()
            await local.value
            await overview?.stop()
        }
    }

    func stop() async {
        epoch &+= 1
        imageRenderer.reset()
        picking.cancel()
        requestTask?.cancel()
        await local.finish()
        await worldMap?.stop()

        await overview?.stop()
    }

    func finish() async {
        await worldMap?.finish()
        await local.finish()
    }
    func isUpdating(_ projection: MapProjection) -> Bool {
        guard let frame = frames[projection] else { return true }
        return !frame.isComplete || frame.geometry?.filter != blockFilter || (mode != .surface && frame.revision != mapTicket)
    }

    func status(_ projection: MapProjection) -> String {
        let plane = effectivePlane
        let view = mode == .surface ? "Surface" : "\(mode == .cave ? "Caves" : mode.rawValue) · \(["X","Y","Z"][projection.depthAxis]) \(plane)"
        let title = blockFilter.isActive ? "\(blockFilter.title) · \(view)" : view
        let frame = frames[projection]
        if isUpdating(projection) {
            let count = frame.map { " · \($0.loaded) / \($0.total) chunks" } ?? ""
            let previous = frame.flatMap { value -> String? in
                guard let geometry = value.geometry,geometry.mode == mode,mode != .surface,geometry.plane != plane else { return nil }
                return " · Showing \(["X","Y","Z"][projection.depthAxis]) \(geometry.plane)"
            } ?? ""
            return "Loading \(title)\(count)\(previous)"
        }
        if mode != .surface,let frame,frame.depths?.contains(where: { $0 >= 0 }) == false {
            return "\(title) · \(blockFilter.isActive ? "No matches in loaded chunks" : mode == .slice ? "No blocks on this plane" : "No blocks in this area")"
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
        if position != cameraPosition,!miniCenters.isEmpty { miniCenters = [:] }
        cameraPosition = position
        self.sideVisible = sideVisible
        local.update(position: position,height: mapHeightRange,bounds: structureBounds,visible: sideVisible,force: force)
        request(force: force)
    }

    private func request(force: Bool = false) {
        guard shown,let document else { return }
        let restored = restoreVisibleScale()
        let structureCenter = structureBounds.map { ($0.lower.vector+$0.upper.vector)/2 }
        let surface = mode == .surface || mode == .isometric
        let position = surface ? structureCenter ?? cameraPosition : cameraPosition
        let center = ColumnAddress(x: Int(floor(position.x/16)),z: Int(floor(position.z/16)))
        let height = surface ? 0 : effectivePlane
        guard force || restored || mapCenter != center || mapHeight != height,let worldMap else { return }
        mapCenter = center; mapHeight = height; mapTicket += 1
        let ticket = mapTicket
        let radius = radius, slice = mode != .surface ? effectivePlane : nil
        let fixedPlane = self.slice
        let projection = projection,mode = surface ? .surface : mode
        storeSettings()
        requestTask?.cancel()
        let epoch = epoch
        let filter = blockFilter
        requestTask = Task {
            let view = await document.snapshot()
            guard ticket == mapTicket,self.epoch == epoch,!Task.isCancelled else { return }
            documentRevision = max(documentRevision,view.revision)
            guard ticket == mapTicket,self.epoch == epoch,!Task.isCancelled else { return }
            if filter.isActive {
                var geometry: MapGeometry
                if projection.depthAxis == 1 {
                    geometry = LocalMapGeometry.surface(at: position,height: mapHeightRange,bounds: view.extent ?? view.initialExtent ?? structureBounds)
                    geometry = MapGeometry(bounds: geometry.bounds,projection: projection,mode: mode,plane: slice ?? Int(floor(position[projection.depthAxis])))
                } else {
                    geometry = MapPlaneSession.geometry(at: position,height: mapHeightRange,projection: projection,projects: mode == .projection,plane: fixedPlane)
                }
                geometry.filter = filter
                await worldMap.update(geometry: geometry,view: view,revision: ticket,includeMarkers: true)
            } else if mode == .surface {
                let geometry = LocalMapGeometry.surface(at: position,height: mapHeightRange,bounds: view.extent ?? view.initialExtent ?? structureBounds)
                await worldMap.update(geometry: geometry,view: view,revision: ticket,includeMarkers: true)
            } else if projection.depthAxis != 1,mode == .slice || mode == .projection {
                let geometry = MapPlaneSession.geometry(at: position,height: mapHeightRange,projection: projection,projects: mode == .projection,plane: fixedPlane)
                await worldMap.update(geometry: geometry,view: view,revision: ticket,includeMarkers: true)
            } else {
                await worldMap.update(center: center,radius: radius,slice: slice,view: view,revision: ticket,projection: projection,mode: mode,verticalCenter: Int(position.y),documentBounds: view.extent ?? view.initialExtent ?? structureBounds,position: position,detailed: true,resolution: detailResolution)
            }

        }
    }

    var mapHeightRange: WorldHeight {
        structureBounds.map { WorldHeight(minimum: $0.lower.y,height: $0.dimensions.y) } ?? worldHeight
    }

    var isStructureMap: Bool { structureBounds != nil }

    func projectCrossSection(_ projection: MapProjection,enabled: Bool) {
        guard let plane = crossSections.first(where: { $0.projection == projection }) else { return }
        plane.projects = enabled
        plane.update(MapPlaneSession.geometry(at: cameraPosition,height: mapHeightRange,projection: projection,projects: enabled,span: plane.span),force: true)
    }

    func zoomCrossSection(_ projection: MapProjection,factor: Double) {
        guard let plane = crossSections.first(where: { $0.projection == projection }) else { return }
        guard factor.isFinite,factor > 0 else { return }
        let span = miniSpans[projection] ?? plane.span
        miniSpans[projection] = min(maximumSpan,max(16,span/factor))
        plane.zoom(factor)
    }

    func crossSectionRegion(at position: SIMD3<Double>,projection: MapProjection = .north,aspect: Double = 1) -> MapViewRegion {
        crossSections.first { $0.projection == projection }?.region(at: position,height: mapHeightRange,aspect: aspect)
            ?? MapViewRegion(center: position,span: 192,projection: projection,verticalSpan: 192*aspect)
    }

    func region(_ projection: MapProjection) -> MapViewRegion {
        let span = (radius*2+1)*16
        if mode == .isometric { return MapViewRegion(center: pinnedCenter ?? cameraPosition,span: span,projection: .top) }
        if projection.depthAxis != 1,mode == .slice || mode == .projection {
            if let pinnedCenter { return MapViewRegion(center: pinnedCenter,span: span,projection: projection) }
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

    var maximumSpan: Double {
        LocalMapGeometry.span
    }

    private func restoreVisibleScale() -> Bool {
        guard shown,region(projection).span > maximumSpan else { return false }
        radius = (maximumSpan/16-1)/2
        pinnedCenter = cameraPosition
        return true
    }

    func scroll(_ motion: MapScrollMotion,size: CGSize,projection: MapProjection,anchor: SIMD2<Double>,frame: MapFrame? = nil) {
        guard MapInteraction.valid(point: CGPoint(x: anchor.x,y: anchor.y),size: size),
              (0...1).contains(anchor.x),(0...1).contains(anchor.y) else { return }
        if !shown {
            navigateMini(motion,at: cameraPosition,projection: projection,size: size,anchor: anchor,frame: frame)
            return
        }
        if mode == .isometric {
            let region = isometricRegion(size: size)
            switch motion {
            case .pan(let pixels):
                guard pixels.x.isFinite,pixels.y.isFinite else { return }
                pinnedCenter = region.panned(SIMD2(pixels.x/size.width,pixels.y/size.height))
            case .zoom(let scale):
                guard scale.isFinite,scale > 0 else { return }
                let next = region.zoomed(by: scale,at: anchor)
                radius = (next.span/16-1)/2
                pinnedCenter = next.center
            }
            if let pinnedCenter { self.pinnedCenter = simd_clamp(pinnedCenter,SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000)) }
            return
        }
        let region = self.region(projection)
        switch motion {
        case .pan(let pixels):
            guard pixels.x.isFinite,pixels.y.isFinite else { return }
            pinnedCenter = simd_clamp(region.panned(SIMD2(pixels.x/size.width,pixels.y/size.height)),
                SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
        case .zoom(let scale):
            guard scale.isFinite,scale > 0 else { return }
            let next = region.zoomed(by: scale,at: anchor,maximumSpan: maximumSpan)
            radius = (next.span/16-1)/2
            pinnedCenter = simd_clamp(next.center,SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
        }
    }

    func pan(_ translation: CGSize,size: CGSize,frame: MapFrame? = nil,projection: MapProjection? = nil) {
        guard MapInteraction.valid(point: CGPoint(x: translation.width,y: translation.height),size: size) else { return }
        let direction = projection ?? frame?.geometry?.projection ?? self.projection
        if shown,mode == .isometric {
            scroll(.pan(SIMD2(translation.width,translation.height)),size: size,projection: direction,anchor: SIMD2(repeating: 0.5))
            return
        }
        if !shown {
            navigateMini(.pan(SIMD2(translation.width,translation.height)),at: cameraPosition,projection: direction,size: size,anchor: SIMD2(repeating: 0.5),frame: frame)
            return
        }
        let region = self.region(direction)
        let center = region.panned(SIMD2(translation.width/size.width,translation.height/size.height))
        pinnedCenter = simd_clamp(center,SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
    }

    func centerOnCamera() { pinnedCenter = nil }

    func isometricRegion(size: CGSize) -> IsometricMapRegion {
        IsometricMapRegion(center: pinnedCenter ?? cameraPosition,span: (radius*2+1)*16,turn: isometricTurn,aspect: size.width/max(1,size.height))
    }

    func resolveIsometric(_ ray: BlockRay,completion: @escaping @MainActor (BlockPosition?) -> Void) {
        guard let document,let store,let bounds = frames[.top]?.geometry?.bounds,
              let distance = ray.distance(to: bounds.lower.vector,bounds.upper.vector+1) else { completion(nil); return }
        let clipped = BlockRay(origin: ray.origin+ray.direction*(distance+0.001),direction: ray.direction,includesFluids: true)
        let epoch = epoch
        let addresses = Set(bounds.columns)
        picking.start { [weak self] ticket in
            let view = await document.snapshot()
            let point = try? await clipped.pick { address in
                guard addresses.contains(address) else { return nil }
                let columns = try await store.cartographyColumns([address])
                return columns[address].map { view.column($0) }
            }
            let current = await document.snapshot()
            guard let self,self.epoch == epoch,picking.accepts(ticket),current.revision == view.revision else { return }
            completion(point)
        }
    }

    func fitWorld() {
        guard let frame = frames[projection],let bounds = frame.geometry?.bounds else { return }
        pinnedCenter = frame.region.center
        let span = min(maximumSpan,Double(max(bounds.dimensions[projection.horizontalAxis],bounds.dimensions[projection.verticalAxis])))
        radius = (span/16-1)/2
    }

    func zoom(_ magnification: Double,projection: MapProjection? = nil,anchor: SIMD2<Double> = SIMD2(repeating: 0.5)) {
        guard shown,magnification.isFinite,magnification > 0 else { return }
        let direction = projection ?? self.projection
        let region = self.region(direction).zoomed(by: magnification,at: anchor,maximumSpan: maximumSpan)
        radius = (region.span/16-1)/2
        pinnedCenter = region.center
    }

    func focus(_ projection: MapProjection?) {
        if let projection,projection != .top {
            mode = .projection
            self.projection = projection
        }
        focused = self.projection
        frame = frames[self.projection]; image = images[self.projection]
        request(force: true)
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
        if blockFilter.isActive,mode == .surface || mode == .isometric { blockFilter = MapBlockFilter() }
        let previous = self.mode
        self.mode = mode
        if mode != .surface { pinnedCenter = cameraPosition; radius = min(radius,(maximumSpan/16-1)/2) }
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

    func setBlockFilter(_ filter: MapBlockFilter) {
        guard filter != blockFilter else { return }
        blockFilter = filter
        picking.cancel()
        if filter.isActive,mode != .projection && mode != .slice {
            mode = .projection
            projection = .top
            focused = .top
            slice = nil
        }
        request(force: true)
    }

    func visibleEntities(_ frame: MapFrame) -> [MapEntity] {
        guard shown,creatureFamily != .all else { return frame.entities }
        return frame.entities.filter { creatureFamily.matches($0,value: creatureIdentifier) }
    }

    func clearFilters() {
        creatureFamily = .all
        creatureIdentifier = ""
        setBlockFilter(MapBlockFilter())
    }

    func setDetailResolution(_ value: Int) {
        let value = min(1536,max(512,value))
        guard shown,value != detailResolution else { return }
        detailResolution = value
    }

    func waitUntilIdle() async {
        await overview?.waitUntilIdle()
        await overview?.waitForHistoryNotice()
        for _ in 0..<8 {
            let ticket = mapTicket
            await requestTask?.value
            await worldMap?.waitUntilIdle()
            await local.waitUntilIdle()
            await imageRenderer.waitUntilIdle()
            if mapTicket == ticket { return }
        }
    }

    func surfaceStatistics() async -> (builds: Int,hits: Int,entries: Int,bytes: Int)? { await worldMap?.surfaceStatistics }

    func diagnostics() async throws -> Data {
        var value = await local.statistics()
        value.expanded = await worldMap?.statistics()
        return try JSONEncoder().encode(value)
    }

}
