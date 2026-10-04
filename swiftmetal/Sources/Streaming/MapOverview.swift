import Foundation
import CryptoKit
import Synchronization

actor MapOverview {
    var localPresentation = false
    let tileCache = MapTileCache()
    private var localCenter = ColumnAddress(x: 0,z: 0)
    func useLocalPresentation() { localPresentation = true }
    func setLocalCenter(_ center: ColumnAddress) {
        guard localPresentation,localCenter != center else { return }
        localCenter = center
        for address in Array(historyTiles.keys) where abs(address.x-center.x) > TerrainRange.chunks || abs(address.z-center.z) > TerrainRange.chunks {
            historyBytes -= historyTiles.removeValue(forKey: address)!.byteCount
            visited.remove(address)
        }
        invalidateSurfaceSources(in: Set(surfaceSourceSignatures.keys.filter { !containsLocally($0) }))
    }
    func containsLocally(_ address: ColumnAddress) -> Bool {
        !localPresentation || abs(address.x-localCenter.x) <= TerrainRange.chunks && abs(address.z-localCenter.z) <= TerrainRange.chunks
    }
    let store: WorldStore
    let materials: MaterialLibrary
    let height: WorldHeight
    let compute = WorkPool(name: "World overview",count: 1)
    let disk: TerrainDiskCache?
    let historyDisk: TerrainDiskCache?
    let writes: DeferredWork<Data>
    let identity: Data
    struct Summary {
        let column: MapOverviewColumn?
        var empty = true
        var bytes: Int { 128+(column?.byteCount ?? 0) }
    }
    var summaries: [Data: Summary] = [:]
    var summaryOrder: [Data] = []
    var summaryBytes = 0
    var visited: Set<ColumnAddress> = []
    var historyTiles: [ColumnAddress: MapOverviewColumn] = [:]
    var historyOrder: [ColumnAddress] = []
    var historyHead = 0
    var historyBytes = 0
    var historyRevision: UInt64 = 0
    var noticeTask: Task<Void,Never>?
    let changed: @MainActor @Sendable () -> Void
    var historyEnabled = false
    var historyLoaded = false
    var indexWrittenAt = 0.0
    var failedReads = 0
    var readIssues: [ColumnAddress: String] = [:]
    let publish: @MainActor @Sendable ([MapFrame]) -> Void
    private var task: Task<Void,Never>?
    private var stopped = false
    var surfaceRequestsAllowed: Bool { localPresentation && !stopped }
    var surfaceSources: [ColumnAddress: MapSurfaceSource] = [:]
    var surfaceSourceOrder: [ColumnAddress] = []
    var surfaceSourceHead = 0
    var surfaceSourceBytes = 0
    var surfaceSourceActiveBytes = 0
    var surfaceSourceSignatures: [ColumnAddress: MapSurfaceSource.Signature] = [:]
    var surfaceSourceTask: Task<Void,Never>?
    var surfaceSourceMetrics = MapSurfaceSourceMetrics()
    private var generation: UInt64 = 0
    private var firstFrameReady = false
    private var readyWaiters: [CheckedContinuation<Void,Never>] = []

    init(store: WorldStore,materials: MaterialLibrary,height: WorldHeight,world: URL,cache: URL?,writes: DeferredWork<Data>? = nil,changed: @escaping @MainActor @Sendable () -> Void = {},publish: @escaping @MainActor @Sendable ([MapFrame]) -> Void) {
        self.changed = changed
        self.store = store; self.materials = materials; self.height = height; self.publish = publish
        disk = cache.map { TerrainDiskCache(directory: $0.appendingPathComponent("MapOverview"),byteLimit: 1024 << 20) }
        self.writes = writes ?? DeferredWork(name: "Map cache writing",countLimit: 256,byteLimit: 8 << 20)
        identity = Data(("Map overview 8\0"+world.standardizedFileURL.path).utf8)+materials.fingerprint
        let folder = Data(SHA256.hash(data: identity)).map { String(format: "%02x",$0) }.joined()
        historyDisk = cache.map { TerrainDiskCache(directory: $0.appendingPathComponent("MapHistory").appendingPathComponent(folder),byteLimit: 0,retainingEntries: true) }
    }

    func start(near center: ColumnAddress,view: DocumentView,publishProgress: Bool = true) {
        guard !stopped else { return }
        task?.cancel()
        generation &+= 1
        let generation = generation
        let height = (view.extent ?? view.initialExtent).map { WorldHeight(minimum: $0.lower.y,height: $0.dimensions.y) } ?? height
        task = Task {
            defer { if generation == self.generation { completeFirstFrame() } }
            guard let catalog = try? await store.mapCatalog(),!Task.isCancelled else { return }
            let points = Set(catalog.keys).union(view.created.keys).sorted {
                let a = abs($0.x-center.x)+abs($0.z-center.z),b = abs($1.x-center.x)+abs($1.z-center.z)
                return a == b ? $0 < $1 : a < b
            }
            guard !points.isEmpty else { return }
            let disk = disk,identity = identity
            let fingerprint = points.sorted().reduce(into: identity+Data("atlas5\0\(height.minimum):\(height.maximum)".utf8)) { data,address in
                data.append(Data("\(address.x),\(address.z):".utf8))
                data.append(catalog[address] ?? Data()); data.append(view.digests[address] ?? Data())
                data.append(view.baselineDigests[address] ?? Data())
                if let created = view.created[address] { data.append(DocumentSource.vacant(address,version: created.dataVersion).digest) }
            }
            let atlasKey = Data(SHA256.hash(data: fingerprint))
            if let disk,let frames = try? await compute.run({ try MapOverviewSnapshot.read(disk,key: atlasKey,total: points.count) }) {
                guard !Task.isCancelled else { return }
                await publish(frames.map { frame in var value = frame; value.revision = view.revision; return value })
                if generation == self.generation { completeFirstFrame() }
                return
            }
            let passes = [points.map { MapOverviewSample(address: $0,lower: $0,size: 1) }]
            let total = passes.reduce(0) { $0+$1.count }
            var done = 0,colors: [BlockState: UInt32] = [:],previous: [MapFrame] = []
            var lastPublish = 0.0
            for (index,pass) in passes.enumerated() {
                var readable = true
                let fallback = previous
                guard let atlas = try? await compute.run({ MapOverviewAtlas(points: points,height: height,fallback: fallback) }) else { return }
                let ordered = pass.sorted {
                    let a = abs($0.address.x-center.x)+abs($0.address.z-center.z)
                    let b = abs($1.address.x-center.x)+abs($1.address.z-center.z)
                    return a == b ? $0.address < $1.address : a < b
                }
                for sample in ordered {
                    guard !Task.isCancelled else { return }
                    var sampleReadable = false
                    for address in [sample.address]+sample.alternatives {
                        guard !Task.isCancelled else { return }
                        let value = await summary(address,stamp: catalog[address],view: view,colors: colors)
                        colors = value.colors
                        sampleReadable = sampleReadable || value.readable
                        if let column = value.column {
                            _ = try? await compute.run { atlas.install(column,sample: sample) }
                            break
                        } else if value.empty,sample.size == 1 {
                            let empty = MapOverviewColumn(address: address,sections: [:],surface: Array(repeating: 0,count: 256),heights: Array(repeating: Int32.min,count: 256))
                            _ = try? await compute.run { atlas.install(empty,sample: sample) }
                        }
                    }
                    readable = readable && sampleReadable
                    done += 1
                    let now = ProcessInfo.processInfo.systemUptime
                    if publishProgress,now-lastPublish >= 0.05 {
                        let loaded = done
                        guard let frames = try? await compute.run({ atlas.frames(loaded: loaded,total: total) }),
                              !Task.isCancelled,generation == self.generation else { return }
                        await publish(frames.map { frame in
                            var value = frame; value.revision = view.revision; value.isComplete = false; return value
                        })
                        completeFirstFrame()
                        lastPublish = ProcessInfo.processInfo.systemUptime
                    }
                }
                guard !Task.isCancelled else { return }
                let final = index == passes.count-1,loaded = done
                guard let frames = try? await compute.run({ atlas.frames(loaded: loaded,total: total) }),!Task.isCancelled else { return }
                previous = frames
                guard final || publishProgress else { continue }
                await publish(frames.map { frame in var value = frame; value.revision = view.revision; value.isComplete = final && readable; return value })
                guard !Task.isCancelled,generation == self.generation else { return }
                if final,readable,let disk {
                    let bytes = frames.reduce(0) { $0 + $1.pixels.count + ($1.depths?.count ?? 0)*4 }
                    writes.enqueue(atlasKey,bytes: bytes) { try? MapOverviewSnapshot.write(frames,to: disk,key: atlasKey) }
                }
                completeFirstFrame()
            }
        }
    }

    func waitForFirstFrame() async {
        if !firstFrameReady { await withCheckedContinuation { readyWaiters.append($0) } }
    }

    func waitUntilIdle() async { await task?.value; await surfaceSourceTask?.value }
    func waitForCache() async {
        await writes.waitUntilIdle()
        persistHistoryIndex()
        await writes.waitUntilIdle()
    }

    private func completeFirstFrame() {
        firstFrameReady = true
        let waiters = readyWaiters; readyWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func stop() {
        persistHistoryIndex(); stopped = true
        surfaceSourceTask?.cancel()
        invalidateSurfaceSources(in: nil)
        noticeTask?.cancel(); task?.cancel(); completeFirstFrame()
    }
}
