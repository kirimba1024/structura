import Concurrency
import WorldModel
import Foundation

actor MapOverview {
    let store: WorldStore
    let materials: MaterialLibrary
    let tileCache = MapTileCache()
    let rasterCache = MapHistoryCache()
    let compute = WorkPool(name: "Local surface",count: 1)
    let changed: @MainActor @Sendable () -> Void
    private var localCenter = ColumnAddress(x: 0,z: 0)
    private var stopped = false
    var surfaceRequestsAllowed: Bool { !stopped }
    var surfaceTiles: MapSurfaceRetention
    var historyTiles: [ColumnAddress: MapSurfaceSnapshot] { surfaceTiles.snapshots }
    var historyRevision: UInt64 = 0
    var noticeTask: Task<Void,Never>?
    var readIssues: [ColumnAddress: String] = [:]
    var surfaceSources: [ColumnAddress: MapSurfaceSource] = [:]
    var surfaceQueuedAt: [ColumnAddress: Double] = [:]
    var surfaceSourceOrder: [ColumnAddress] = []
    var surfaceSourceHead = 0
    var surfaceSourceBytes = 0
    var surfaceSourceActiveBytes = 0
    var surfaceSourceSignatures: [ColumnAddress: MapSurfaceSource.Signature] = [:]
    var surfaceSourceTask: Task<Void,Never>?
    var surfaceSourceMetrics = MapSurfaceSourceMetrics()
    var lastMissingColumns = 0
    var lastMissingSources = 0

    func statistics() -> MapHistoryMetrics {
        MapHistoryMetrics(columns: surfaceTiles.count,bytes: surfaceTiles.activeBytes,revision: historyRevision,
            missingColumns: lastMissingColumns,missingKnownColumns: lastMissingSources,source: cachedSurfaceStatistics(),raster: rasterCache.statistics,
            retained: surfaceTiles.statistics)
    }

    init(store: WorldStore,materials: MaterialLibrary,surfaceByteLimit: Int = 256 << 20,changed: @escaping @MainActor @Sendable () -> Void = {}) {
        self.store = store; self.materials = materials; self.changed = changed
        surfaceTiles = MapSurfaceRetention(byteLimit: surfaceByteLimit)
    }

    func setLocalCenter(_ center: ColumnAddress) {
        guard localCenter != center else { return }
        localCenter = center
        if surfaceTiles.restrict(to: containsLocally) { historyRevision &+= 1 }
        discardSurfaceRequests(in: Set(surfaceSourceSignatures.keys.filter { !containsLocally($0) }))
    }

    func containsLocally(_ address: ColumnAddress) -> Bool {
        abs(address.x-localCenter.x) <= TerrainRange.chunks+2 && abs(address.z-localCenter.z) <= TerrainRange.chunks+2
    }

    func distanceFromCenter(_ address: ColumnAddress) -> Int { abs(address.x-localCenter.x)+abs(address.z-localCenter.z) }

    func waitUntilIdle() async { await surfaceSourceTask?.value }

    func stop() {
        stopped = true
        surfaceSourceTask?.cancel()
        invalidateSurfaceSources(in: nil)
        surfaceTiles.clear()
        noticeTask?.cancel()
    }
}
