import Assets
import Concurrency
import Foundation
import MapsCore
import Meshing
import WorldModel

package actor MapOverview {
    package static let surfacePreparationConcurrency = 2
    package let store: WorldStore
    package let materials: MaterialLibrary
    package let tileCache = MapTileCache()
    package let rasterCache = MapHistoryCache()
    package let compute: WorkPool
    package let changed: @MainActor @Sendable () -> Void
    package let waitForNotice: @Sendable () async throws -> Void
    let surfaceSourceID = UUID()
    private var localCenter = ColumnAddress(x: 0, z: 0)
    private var stopped = false
    package var surfaceRequestsAllowed: Bool { !stopped }
    package var surfaceTiles: MapSurfaceRetention
    package var historyTiles: [ColumnAddress: MapSurfaceSnapshot] { surfaceTiles.snapshots }
    package var historyRevision: UInt64 = 0
    package var noticeTask: Task<Void, Never>?
    var visibleSurface: BlockSelection?
    var earlyNoticeRevision: UInt64?
    package var surfaceSources: [ColumnAddress: MapSurfaceSource] = [:]
    package var surfaceQueuedAt: [ColumnAddress: Double] = [:]
    package var surfaceSourceOrder: [ColumnAddress] = []
    package var surfaceSourceHead = 0
    package var surfaceSourceBytes = 0
    package var surfaceSourceActiveBytes = 0
    package var surfaceSourceActiveCount = 0
    package var surfaceSourceSignatures: [ColumnAddress: MapSurfaceSource.Signature] = [:]
    package var surfaceSourceTask: Task<Void, Never>?
    package var surfaceSourceMetrics = MapSurfaceSourceMetrics()
    private(set) var reportSurfaceIssue: @Sendable (MapIssue?) async -> Void = { _ in }
    package var lastMissingColumns = 0
    package var lastMissingSources = 0

    package func statistics() -> MapHistoryMetrics {
        MapHistoryMetrics(
            columns: surfaceTiles.count, bytes: surfaceTiles.activeBytes, revision: historyRevision,
            missingColumns: lastMissingColumns, missingKnownColumns: lastMissingSources, source: cachedSurfaceStatistics(), raster: rasterCache.statistics,
            retained: surfaceTiles.statistics)
    }

    package init(store: WorldStore, materials: MaterialLibrary, surfaceByteLimit: Int = 256 << 20, changed: @escaping @MainActor @Sendable () -> Void = {}) {
        self.init(
            store: store, materials: materials, surfaceByteLimit: surfaceByteLimit,
            waitForNotice: { try await Task.sleep(for: .milliseconds(200)) }, changed: changed)
    }

    package init(
        store: WorldStore, materials: MaterialLibrary, surfaceByteLimit: Int = 256 << 20,
        compute: WorkPool = WorkPool(name: "Local surface", count: MapOverview.surfacePreparationConcurrency),
        waitForNotice: @escaping @Sendable () async throws -> Void,
        changed: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.store = store
        self.materials = materials
        self.compute = compute
        self.changed = changed
        self.waitForNotice = waitForNotice
        surfaceTiles = MapSurfaceRetention(byteLimit: surfaceByteLimit)
    }

    package func setLocalCenter(_ center: ColumnAddress) {
        guard localCenter != center else { return }
        localCenter = center
        if surfaceTiles.restrict(to: containsLocally) { historyRevision &+= 1 }
        discardSurfaceRequests(in: Set(surfaceSourceSignatures.keys.filter { !containsLocally($0) }))
    }

    func reportSurfaceIssues(_ handler: @escaping @Sendable (MapIssue?) async -> Void) {
        reportSurfaceIssue = handler
    }

    package func containsLocally(_ address: ColumnAddress) -> Bool {
        abs(address.x - localCenter.x) <= TerrainRange.chunks + 2 && abs(address.z - localCenter.z) <= TerrainRange.chunks + 2
    }

    package func distanceFromCenter(_ address: ColumnAddress) -> Int { abs(address.x - localCenter.x) + abs(address.z - localCenter.z) }

    package func setVisibleSurface(_ bounds: BlockSelection?) {
        guard surfaceRequestsAllowed, !Task.isCancelled else { return }
        visibleSurface = bounds
    }

    package func waitUntilIdle() async { while let task = surfaceSourceTask { await task.value } }

    package func stop() {
        stopped = true
        surfaceSourceTask?.cancel()
        invalidateSurfaceSources(in: nil)
        surfaceTiles.clear()
        noticeTask?.cancel()
    }
}
