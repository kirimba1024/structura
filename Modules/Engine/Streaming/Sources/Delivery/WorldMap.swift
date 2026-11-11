import Assets
import Concurrency
import Document
import Foundation
import MapsCore
import Meshing
import QuartzCore
import WorldModel

package actor WorldMap {
    package let store: WorldStore
    package let materials: MaterialLibrary
    private let height: WorldHeight
    package let compute = WorkPool(name: "Map preparation", count: 1)
    package let surfaces = MapSurfaceCache()
    package let tileCache = MapTileCache()
    package let localPresentation: Bool
    package let publish: @MainActor @Sendable (MapFrame) -> Void
    private var icons: [String: EntityIcon?] = [:]
    private var task: Task<Void, Never>?
    private var pending: MapProjectionRequest?
    private var generation: UInt64 = 0
    package var overview: MapOverview?
    package let projections: MapProjectionCache
    package var ticket: UInt64 = 0
    package var historyRevision: UInt64 = 0
    package var cachedRevision: UInt64 = 0
    package var metrics = MapPreparationMetrics()
    package var requestStartedAt: [UInt64: Double] = [:]

    package func statistics() -> MapPreparationMetrics {
        var result = metrics
        let cache = projections.rasters.statistics
        result.rasterCache = MapRasterMetrics(
            builds: cache.builds, hits: cache.hits, entries: cache.entries, bytes: cache.bytes,
            reusedProducts: cache.reused, reusedTexturePixels: cache.textureReuses, rayMilliseconds: cache.rayMilliseconds,
            textureMilliseconds: cache.textureMilliseconds)
        return result
    }

    package func deliver(_ frame: MapFrame) async {
        metrics.published += 1
        metrics.lastMilliseconds = requestStartedAt[frame.revision].map { (ProcessInfo.processInfo.systemUptime - $0) * 1000 }
        metrics.knownPixels = frame.known?.reduce(0) { $0 + ($1 == 0 ? 0 : 1) } ?? frame.width * frame.height
        metrics.totalPixels = frame.width * frame.height
        metrics.loadedColumns = frame.loaded
        metrics.requestedColumns = frame.geometry?.columns.count ?? frame.total
        metrics.plane = frame.geometry?.plane
        metrics.mode = frame.geometry?.mode.rawValue
        await publish(frame)
    }

    package init(
        store: WorldStore, materials: MaterialLibrary, height: WorldHeight = .overworld,
        localPresentation: Bool = false, projections: MapProjectionCache = MapProjectionCache(), publish: @escaping @MainActor @Sendable (MapFrame) -> Void
    ) {
        self.store = store
        self.materials = materials
        self.height = height
        self.publish = publish
        self.localPresentation = localPresentation
        self.projections = projections
    }

    package func update(
        center: ColumnAddress, radius: Double, slice: Int?, view: DocumentView, revision: UInt64,
        projection: OrthographicProjection = .top, mode: MapMode = .surface, verticalCenter: Int = 64,
        documentBounds: BlockSelection? = nil, position: SIMD3<Double>? = nil, detailed: Bool = false, resolution: Int = 1024
    ) {
        guard revision > ticket else { return }
        let radius = min(1_875_000, max(-0.375, radius))
        let mini = !detailed && projection == .top && mode == .surface && documentBounds == nil
        let centerPosition =
            mini
            ? SIMD3(Double(center.x * 16 + 8), Double(verticalCenter), Double(center.z * 16 + 8))
            : position ?? SIMD3(Double(center.x * 16 + 8), Double(verticalCenter), Double(center.z * 16 + 8))
        var geometry = MapGeometry.viewport(
            center: centerPosition, radius: mini ? Double(max(1, Int(radius))) : radius,
            projection: projection, mode: mode, plane: slice, worldHeight: height, documentBounds: documentBounds,
            resolution: detailed ? min(1536, max(512, resolution)) : nil)
        if mini || detailed && projection == .top && mode == .surface && geometry.width * geometry.step <= 528 { geometry.step = 1 }
        update(geometry: geometry, view: view, revision: revision, includeMarkers: !mini)
    }

    package func update(geometry: MapGeometry, view: DocumentView, revision: UInt64, includeMarkers: Bool = true) {
        guard revision > max(ticket, pending?.ticket ?? 0) else { return }
        let request = MapProjectionRequest(geometry: geometry, view: view, ticket: revision, includeMarkers: includeMarkers)
        if localPresentation {
            pending = request
            guard task == nil else { return }
            let generation = generation
            task = Task {
                defer { if self.generation == generation { task = nil } }
                while self.generation == generation, let request = pending, !Task.isCancelled {
                    pending = nil
                    ticket = request.ticket
                    await projected(request)
                }
            }
            return
        }
        task?.cancel()
        ticket = revision
        task = Task {
            guard !Task.isCancelled, ticket == revision else { return }
            await projected(request)
        }
    }

    package var surfaceStatistics: (builds: Int, hits: Int, entries: Int, bytes: Int) { surfaces.statistics }

    package func useOverview(_ value: MapOverview) { overview = value }

    package func markers(_ entities: [WorldEntity], geometry: MapGeometry) async -> ([MapEntity], [String: EntityIcon]) {
        let axis = geometry.projection.depthAxis
        let range = geometry.mode == .slice ? 1 : geometry.mode == .surface || geometry.mode == .projection ? Int.max : 16
        var chosen: [(WorldEntity, BlockPosition)] = []
        for entity in entities where !["minecraft:marker", "minecraft:area_effect_cloud"].contains(entity.id) {
            let p = BlockPosition(
                x: Int(floor(entity.position.x)), y: Int(floor(entity.position.y)), z: Int(floor(entity.position.z)))
            guard geometry.bounds.contains(p), range == Int.max || abs([p.x, p.y, p.z][axis] - geometry.plane) <= range
            else { continue }
            if geometry.startsAtPlane, !geometry.depthRange(isCave: false).contains(geometry.coordinate(p).z) { continue }
            chosen.append((entity, p))
            if chosen.count == 4096 { break }
        }
        guard let models = materials.objects else {
            return (chosen.map { MapEntity(name: ObjectNames.label($0.0), position: $0.1, entity: $0.0) }, [:])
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
                return MapEntity(name: ObjectNames.label(item.0), position: item.1, entity: item.0)
            }
            images[key] = icon
            return MapEntity(name: ObjectNames.label(item.0), position: item.1, icon: key, entity: item.0)
        }
        return (result, images)
    }

    package func invalidate(revision: UInt64) {
        guard revision > ticket else { return }
        ticket = revision
        cancelPending()
    }

    package func stop() {
        ticket += 1
        cancelPending()
    }
    package func finish() async {
        ticket += 1
        let running = cancelPending()
        await running?.value
    }
    package func waitUntilIdle() async { await task?.value }

    @discardableResult
    private func cancelPending() -> Task<Void, Never>? {
        generation &+= 1
        pending = nil
        let running = task
        task = nil
        running?.cancel()
        return running
    }

}
