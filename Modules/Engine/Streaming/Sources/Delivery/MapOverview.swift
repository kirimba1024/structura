import Meshing
import Assets
import Concurrency
import WorldModel
import Foundation

package actor MapOverview {
    package let store: WorldStore
    package let materials: MaterialLibrary
    package let tileCache = MapTileCache()
    package let rasterCache = MapHistoryCache()
    package let compute = WorkPool(name: "Local surface",count: 1)
    package let changed: @MainActor @Sendable () -> Void
    private var localCenter = ColumnAddress(x: 0,z: 0)
    private var stopped = false
    package var surfaceRequestsAllowed: Bool { !stopped }
    package var surfaceTiles: MapSurfaceRetention
    package var historyTiles: [ColumnAddress: MapSurfaceSnapshot] { surfaceTiles.snapshots }
    package var historyRevision: UInt64 = 0
    package var noticeTask: Task<Void,Never>?
    package var readIssues: [ColumnAddress: String] = [:]
    nonisolated let surfaceQueue = MapSurfaceQueue()
    package var surfaceSourceMetrics = MapSurfaceSourceMetrics()
    package var lastMissingColumns = 0
    package var lastMissingSources = 0

    package func statistics() -> MapHistoryMetrics {
        MapHistoryMetrics(columns: surfaceTiles.count,bytes: surfaceTiles.activeBytes,revision: historyRevision,
            missingColumns: lastMissingColumns,missingKnownColumns: lastMissingSources,source: cachedSurfaceStatistics(),raster: rasterCache.statistics,
            retained: surfaceTiles.statistics)
    }

    package init(store: WorldStore,materials: MaterialLibrary,surfaceByteLimit: Int = 256 << 20,changed: @escaping @MainActor @Sendable () -> Void = {}) {
        self.store = store; self.materials = materials; self.changed = changed
        surfaceTiles = MapSurfaceRetention(byteLimit: surfaceByteLimit)
    }

    package func setLocalCenter(_ center: ColumnAddress) {
        guard localCenter != center else { return }
        localCenter = center
        if surfaceTiles.restrict(to: containsLocally) { historyRevision &+= 1 }
        surfaceQueue.setCenter(center)
    }

    package func containsLocally(_ address: ColumnAddress) -> Bool {
        abs(address.x-localCenter.x) <= TerrainRange.chunks+2 && abs(address.z-localCenter.z) <= TerrainRange.chunks+2
    }

    package func waitUntilIdle() async { while let task = surfaceQueue.task { await task.value } }

    package func stop() {
        stopped = true
        surfaceQueue.stop()
        invalidateSurfaceSources(in: nil)
        surfaceTiles.clear()
        noticeTask?.cancel()
    }
}
