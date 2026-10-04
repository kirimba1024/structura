import Foundation
import QuartzCore

actor WorldMap {
    let store: WorldStore
    let materials: MaterialLibrary
    private let height: WorldHeight
    let compute = WorkPool(name: "Map preparation", count: 1)
    let surfaces = MapSurfaceCache()
    let tileCache = MapTileCache()
    let localPresentation: Bool
    let publish: @MainActor @Sendable (MapFrame) -> Void
    private var icons: [String: EntityIcon?] = [:]
    private var task: Task<Void, Never>?
    private var pending: (MapGeometry,DocumentView,UInt64,Bool)?
    private var generation: UInt64 = 0
    var overview: MapOverview?
    var projectedFrames: [(geometry: MapGeometry, dependencies: DocumentDependencies, frame: MapFrame)] = []
    var ticket: UInt64 = 0
    var historyRevision: UInt64 = 0
    var cachedRevision: UInt64 = 0

    init(
        store: WorldStore, materials: MaterialLibrary, height: WorldHeight = .overworld,
        localPresentation: Bool = false,publish: @escaping @MainActor @Sendable (MapFrame) -> Void
    ) {
        self.store = store
        self.materials = materials
        self.height = height
        self.publish = publish
        self.localPresentation = localPresentation
    }

    func update(
        center: ColumnAddress, radius: Double, slice: Int?, view: DocumentView, revision: UInt64,
        projection: MapProjection = .top, mode: MapMode = .surface, verticalCenter: Int = 64,
        documentBounds: BlockSelection? = nil, position: SIMD3<Double>? = nil, detailed: Bool = false, resolution: Int = 1024
    ) {
        guard revision > ticket else { return }
        let radius = min(1_875_000,max(-0.375,radius))
        let mini = !detailed && projection == .top && mode == .surface && documentBounds == nil
        let centerPosition = mini
            ? SIMD3(Double(center.x*16+8),Double(verticalCenter),Double(center.z*16+8))
            : position ?? SIMD3(Double(center.x*16+8),Double(verticalCenter),Double(center.z*16+8))
        var geometry = MapGeometry.viewport(center: centerPosition,radius: mini ? Double(max(1,Int(radius))) : radius,
            projection: projection,mode: mode,plane: slice,worldHeight: height,documentBounds: documentBounds,resolution: detailed ? min(1536,max(512,resolution)) : nil)
        if mini || detailed && projection == .top && mode == .surface && geometry.width*geometry.step <= 528 { geometry.step = 1 }
        update(geometry: geometry,view: view,revision: revision,includeMarkers: !mini)
    }

    func update(geometry: MapGeometry,view: DocumentView,revision: UInt64,includeMarkers: Bool = true) {
        guard revision > ticket else { return }
        if localPresentation {
            pending = (geometry,view,revision,includeMarkers)
            guard task == nil else { return }
            let generation = generation
            task = Task {
                defer { if self.generation == generation { task = nil } }
                while self.generation == generation,let request = pending,!Task.isCancelled {
                    pending = nil
                    ticket = request.2
                    await projected(request.0,view: request.1,ticket: request.2,includeMarkers: request.3)
                }
            }
            return
        }
        task?.cancel()
        ticket = revision
        task = Task {
            guard !Task.isCancelled,ticket == revision else { return }
            await projected(geometry,view: view,ticket: revision,includeMarkers: includeMarkers)
        }
    }

    var surfaceStatistics: (builds: Int,hits: Int,entries: Int,bytes: Int) { surfaces.statistics }

    func useOverview(_ value: MapOverview) { overview = value }

    func markers(_ entities: [WorldEntity], geometry: MapGeometry) async -> ([MapEntity], [String: EntityIcon])
    {
        let axis = geometry.projection.depthAxis
        let range = geometry.mode == .slice ? 1 : geometry.mode == .surface ? Int.max : 16
        var chosen: [(WorldEntity, BlockPosition)] = []
        for entity in entities where !["minecraft:marker", "minecraft:area_effect_cloud"].contains(entity.id) {
            let p = BlockPosition(
                x: Int(floor(entity.position.x)), y: Int(floor(entity.position.y)), z: Int(floor(entity.position.z)))
            guard geometry.bounds.contains(p), range == Int.max || abs([p.x, p.y, p.z][axis] - geometry.plane) <= range
            else { continue }
            chosen.append((entity, p))
            if chosen.count == 4096 { break }
        }
        guard let models = materials.objects else {
            return (chosen.map { MapEntity(name: ObjectNames.label($0.0), position: $0.1) }, [:])
        }
        let keys = chosen.map { EntityIcons.key($0.0, models: models) }
        var missing: [String: WorldEntity] = [:]
        for (key, item) in zip(keys, chosen) {
            if let key, icons[key] == nil, missing[key] == nil { missing[key] = item.0 }
        }
        if !missing.isEmpty {
            let requested = missing
            let made = (try? await compute.run { requested.mapValues { EntityIcons.icon($0, models: models) } }) ?? [:]
            if icons.count + made.count > 512 { icons.removeAll() }
            icons.merge(made) { _, new in new }
        }
        var images: [String: EntityIcon] = [:]
        let result = zip(keys, chosen).map { key, item -> MapEntity in
            guard let key, let icon = icons[key] ?? nil else {
                return MapEntity(name: ObjectNames.label(item.0), position: item.1)
            }
            images[key] = icon
            return MapEntity(name: ObjectNames.label(item.0), position: item.1, icon: key)
        }
        return (result, images)
    }

    func invalidate(revision: UInt64) {
        guard revision > ticket else { return }
        ticket = revision
        cancelPending()
    }

    func stop() {
        ticket += 1
        cancelPending()
    }
    func finish() async {
        ticket += 1
        let running = cancelPending()
        await running?.value
    }
    func waitUntilIdle() async { await task?.value }

    @discardableResult
    private func cancelPending() -> Task<Void,Never>? {
        generation &+= 1
        pending = nil
        let running = task
        task = nil
        running?.cancel()
        return running
    }

}
