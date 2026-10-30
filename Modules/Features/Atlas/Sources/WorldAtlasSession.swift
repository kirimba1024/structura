import AtlasCore
import Concurrency
import Foundation
import Minecraft
import Observation
import WorldModel

@Observable @MainActor package final class WorldAtlasSession {
    package private(set) var index: WorldAtlasIndex?
    package private(set) var footprint: AtlasFootprint?
    package private(set) var manifest: WorldAtlasManifest?
    package private(set) var images: [AtlasTileKey: WorldAtlasImage] = [:]
    package private(set) var imageRevision: UInt64 = 0
    package private(set) var progress: WorldAtlasProgress?
    package private(set) var failure: String?
    package private(set) var running = false
    package private(set) var stopped = false
    package var pointFailure: String?
    package var viewport = WorldAtlasViewport()
    package var issue: (@MainActor (String) -> Void)?
    @ObservationIgnored private let work = LatestTask()
    @ObservationIgnored private let loading = LatestTask()
    @ObservationIgnored private let store = WorldAtlasImages()
    @ObservationIgnored private var request: WorldAtlasRequest?
    @ObservationIgnored private var executable: URL?
    @ObservationIgnored private var available = Set<AtlasTileKey>()
    @ObservationIgnored private var size = SIMD2<Double>(720, 480)
    @ObservationIgnored private var needsFit = true
    @ObservationIgnored private var demand: UInt64 = 0
    @ObservationIgnored private var imageSource: String?

    package init() {}
    package var canNavigate: Bool { manifest != nil && imageSource == manifest?.sourceKey && !running && !stopped && failure == nil }
    package var status: String {
        if let failure { return failure }
        if stopped { return "World atlas stopped · partial coverage" }
        guard let progress, running else {
            if let manifest {
                let unavailable = manifest.notGenerated + manifest.failed
                return unavailable == 0
                    ? "Saved terrain · \(manifest.columns.formatted()) chunks"
                    : "Saved terrain · \((manifest.columns - unavailable).formatted()) known chunks · \(unavailable.formatted()) unavailable"
            }
            return "World atlas"
        }
        let title: String
        switch progress.phase {
        case .checking: title = "Checking saved terrain"
        case .resources: title = "Loading atlas resources"
        case .catalog: title = "Indexing saved chunks"
        case .building: title = "Preparing world atlas"
        case .finishing: title = "Finishing world overview"
        }
        if let total = progress.total, total > 0 { return title + " · \(progress.completed.formatted())/\(total.formatted())" }
        return title + "…"
    }

    package func open(_ request: WorldAtlasRequest, executable: URL) {
        let changed = self.request?.world != request.world
        cancel()
        self.request = request
        self.executable = executable
        running = true
        stopped = false
        failure = nil
        pointFailure = nil
        manifest = nil
        if changed {
            footprint = nil
            images = [:]
            imageRevision &+= 1
            imageSource = nil
            index = nil
            available = []
            needsFit = true
        }
        progress = WorldAtlasProgress(phase: .checking, completed: 0, total: nil)
        work.start { [weak self] ticket in
            guard let self else { return }
            do {
                let previous = try? await Task.detached(priority: .utility) { try WorldAtlasCache.latest(root: request.cache, world: request.world) }.value
                guard work.accepts(ticket) else { return }
                if let previous {
                    index = WorldAtlasIndex(
                        sourceKey: previous.sourceKey, level: previous.level, side: previous.side,
                        bounds: previous.bounds, columns: previous.columns, totalTiles: previous.tiles.count)
                    available = Set(previous.tiles)
                    fitIfNeeded()
                    requestImages()
                }
                for try await event in WorldAtlasProcess.events(request: request, executable: executable) {
                    guard work.accepts(ticket) else { return }
                    switch event {
                    case .progress(let value): progress = value
                    case .footprint(let value):
                        footprint = value
                        fitIfNeeded()
                    case .indexed(let value):
                        if index?.sourceKey != value.sourceKey { available = [] }
                        index = value
                        fitIfNeeded()
                    case .tile(let key):
                        loading.cancel()
                        demand &+= 1
                        if let source = index?.sourceKey { await store.invalidate(key, source: source) }
                        guard work.accepts(ticket) else { return }
                        available.insert(key)
                        requestImages()
                    case .completed(let value):
                        index = WorldAtlasIndex(
                            sourceKey: value.sourceKey, level: value.level, side: value.side,
                            bounds: value.bounds, columns: value.columns, totalTiles: value.tiles.count)
                        manifest = value
                        available = Set(value.tiles)
                        fitIfNeeded()
                        requestImages()
                        for entry in value.issues { issue?("World atlas · \(entry.phase) · \(entry.location): \(entry.reason)") }
                    case .failed(let message): failure = message
                    }
                }
                guard work.accepts(ticket) else { return }
                running = false
                progress = nil
                if let failure { issue?(failure) }
            } catch is CancellationError {
            } catch {
                guard work.accepts(ticket) else { return }
                running = false
                failure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }
    package func refresh() {
        guard let request, let executable else { return }
        open(request, executable: executable)
    }
    package func cancel() {
        work.cancel()
        loading.cancel()
        if running { stopped = true }
        running = false
    }
    package func retire() {
        cancel()
        images = [:]
        imageRevision &+= 1
        imageSource = nil
        available = []
        index = nil
        footprint = nil
        manifest = nil
        request = nil
        executable = nil
        Task { await store.clear() }
    }
    package func clearCache() {
        guard let request else { return }
        cancel()
        work.start { [weak self] ticket in
            guard let self else { return }
            do {
                try await WorldAtlasProcess.clearCache(request)
                guard work.accepts(ticket) else { return }
                await store.clear()
                images = [:]
                imageRevision &+= 1
                imageSource = nil
                available = []
                index = nil
                footprint = nil
                manifest = nil
                failure = nil
                stopped = false
                needsFit = true
            } catch is CancellationError {
            } catch {
                guard work.accepts(ticket) else { return }
                failure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }
    package func resize(_ size: SIMD2<Double>) {
        guard size.x.isFinite, size.y.isFinite, size.x > 0, size.y > 0 else { return }
        self.size = size
        fitIfNeeded()
        requestImages()
    }
    package func fit() {
        needsFit = true
        fitIfNeeded()
        requestImages()
    }
    package func pan(_ delta: SIMD2<Double>) {
        viewport.pan(delta)
        requestImages()
    }
    package func zoom(_ factor: Double, at point: SIMD2<Double>? = nil) {
        viewport.zoom(factor, at: point ?? size / 2, size: size)
        requestImages()
    }
    package func surface(at point: SIMD2<Double>) -> BlockPosition? {
        guard canNavigate else { return nil }
        let world = viewport.world(at: point, size: size)
        guard world.x.isFinite, world.y.isFinite, world.x >= Double(WorldLimits.horizontal.lowerBound), world.x <= Double(WorldLimits.horizontal.upperBound),
            world.y >= Double(WorldLimits.horizontal.lowerBound), world.y <= Double(WorldLimits.horizontal.upperBound)
        else { return nil }
        return images.values.lazy.compactMap { $0.surface(x: Int(floor(world.x)), z: Int(floor(world.y))) }.first
    }
    package func wait() async {
        await work.wait()
        await loading.wait()
    }

    private func fitIfNeeded() {
        guard needsFit, size.x > 32, size.y > 32, let bounds = index?.bounds ?? footprint?.bounds else { return }
        viewport.fit(bounds: bounds, size: size)
        needsFit = false
    }
    private func requestImages() {
        guard let request, let index, !available.isEmpty else { return }
        demand &+= 1
        let demand = demand
        let source = index.sourceKey
        let available = available
        let viewport = viewport
        let size = size
        let desired = max(index.level, min(16, Int(floor(log2(max(1, viewport.blocksPerPoint))))))
        let levels = Set(available.map(\.level)).sorted { (abs($0 - desired), $0) < (abs($1 - desired), $1) }
        guard let level = levels.first else { return }
        let low = viewport.world(at: .zero, size: size)
        let high = viewport.world(at: size, size: size)
        let keys = available.filter { key in
            key.level == level && Double((key.x + 1) * key.span) > low.x && Double(key.x * key.span) < high.x
                && Double((key.z + 1) * key.span) > low.y && Double(key.z * key.span) < high.y
        }.sorted()
        loading.start(coalescing: true) { [weak self] ticket in
            guard let self else { return }
            do {
                let result = try await store.load(Array(keys.prefix(64)), root: request.cache, source: source, world: request.world)
                guard loading.accepts(ticket), self.demand == demand, self.index?.sourceKey == source else { return }
                images = result
                imageSource = source
                imageRevision &+= 1
            } catch is CancellationError {
            } catch {
                guard loading.accepts(ticket), self.demand == demand else { return }
                failure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }
}
