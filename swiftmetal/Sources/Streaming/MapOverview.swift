import Foundation

actor MapOverview {
    let store: WorldStore
    let materials: MaterialLibrary
    let tileCache = MapTileCache()
    let compute = WorkPool(name: "Local surface",count: 1)
    let changed: @MainActor @Sendable () -> Void
    private var localCenter = ColumnAddress(x: 0,z: 0)
    private var stopped = false
    var surfaceRequestsAllowed: Bool { !stopped }
    var historyTiles: [ColumnAddress: MapOverviewColumn] = [:]
    var historyOrder: [ColumnAddress] = []
    var historyHead = 0
    var historyBytes = 0
    var historyRevision: UInt64 = 0
    var noticeTask: Task<Void,Never>?
    var readIssues: [ColumnAddress: String] = [:]
    var surfaceSources: [ColumnAddress: MapSurfaceSource] = [:]
    var surfaceSourceOrder: [ColumnAddress] = []
    var surfaceSourceHead = 0
    var surfaceSourceBytes = 0
    var surfaceSourceActiveBytes = 0
    var surfaceSourceSignatures: [ColumnAddress: MapSurfaceSource.Signature] = [:]
    var surfaceSourceTask: Task<Void,Never>?
    var surfaceSourceMetrics = MapSurfaceSourceMetrics()

    init(store: WorldStore,materials: MaterialLibrary,changed: @escaping @MainActor @Sendable () -> Void = {}) {
        self.store = store; self.materials = materials; self.changed = changed
    }

    func setLocalCenter(_ center: ColumnAddress) {
        guard localCenter != center else { return }
        localCenter = center
        let expired = historyTiles.keys.filter { !containsLocally($0) }
        for address in expired {
            historyBytes -= historyTiles.removeValue(forKey: address)!.byteCount
        }
        if !expired.isEmpty {
            historyOrder = historyOrder.dropFirst(historyHead).filter { historyTiles[$0] != nil }
            historyHead = 0; historyRevision &+= 1
        }
        invalidateSurfaceSources(in: Set(surfaceSourceSignatures.keys.filter { !containsLocally($0) }))
    }

    func containsLocally(_ address: ColumnAddress) -> Bool {
        abs(address.x-localCenter.x) <= TerrainRange.chunks && abs(address.z-localCenter.z) <= TerrainRange.chunks
    }

    func waitUntilIdle() async { await surfaceSourceTask?.value }

    func stop() {
        stopped = true
        surfaceSourceTask?.cancel()
        invalidateSurfaceSources(in: nil)
        noticeTask?.cancel()
    }
}
