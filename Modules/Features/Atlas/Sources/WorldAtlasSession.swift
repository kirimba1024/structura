import AtlasCore
import Concurrency
import Foundation
import Minecraft
import Observation
import WorldModel

@Observable @MainActor package final class WorldAtlasSession {
    package private(set) var index: WorldAtlasIndex?
    package private(set) var footprint: AtlasFootprint?
    package private(set) var overviews: [AtlasOverview] = []
    package private(set) var manifest: WorldAtlasManifest?
    package private(set) var images: [AtlasTileKey: WorldAtlasImage] = [:]
    package private(set) var imageRevision: UInt64 = 0
    package private(set) var progress: WorldAtlasProgress?
    package private(set) var statistics: WorldAtlasStatistics?
    private var preparationFailure: String?
    private var imageFailure: String?
    package private(set) var running = false
    package private(set) var paused = false
    package private(set) var stopped = false
    package var pointFailure: String?
    package var viewport = WorldAtlasViewport()
    package var issue: (@MainActor (String) -> Void)?
    @ObservationIgnored private let work = LatestTask()
    @ObservationIgnored private let loading = LatestTask()
    @ObservationIgnored private let store = WorldAtlasImages()
    @ObservationIgnored private var request: WorldAtlasRequest?
    @ObservationIgnored private var executable: URL?
    @ObservationIgnored private var worker: WorldAtlasProcess.Control?
    @ObservationIgnored private var available = Set<AtlasTileKey>() {
        didSet { tileLevels = Dictionary(grouping: available, by: \.level).mapValues(Set.init) }
    }
    @ObservationIgnored private var tileLevels: [Int: Set<AtlasTileKey>] = [:]
    @ObservationIgnored private var size = SIMD2<Double>(720, 480)
    @ObservationIgnored private var displayScale = 1.0
    @ObservationIgnored private var needsFit = true
    @ObservationIgnored private var demand: UInt64 = 0
    @ObservationIgnored private var imageSource: String?
    @ObservationIgnored private var imageLease: WorldAtlasCache.Lease?
    @ObservationIgnored private var imageRequest: (source: String, keys: Set<AtlasTileKey>)?
    @ObservationIgnored private var imageLevel: Int?

    @MainActor private final class ImageDelivery {
        var values: [AtlasTileKey: WorldAtlasImage]
        init(_ values: [AtlasTileKey: WorldAtlasImage]) { self.values = values }
    }

    package init() {}
    deinit { worker?.cancel() }
    package var overview: AtlasOverview? { overviews.last }
    package var failure: String? { preparationFailure ?? imageFailure }
    package var canNavigate: Bool { manifest != nil && imageSource == manifest?.sourceKey && !running && !stopped && failure == nil }
    package var status: String {
        if let failure { return failure }
        if paused {
            if let progress, let total = progress.total, total > 0 { return "World atlas paused · \(progress.completed.formatted())/\(total.formatted())" }
            return "World atlas paused"
        }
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
        if self.request?.matches(request) == true, self.executable == executable, preparationFailure == nil,
            manifest != nil || running && worker?.cancelled == false
        {
            resume()
            return
        }
        begin(request, executable: executable)
    }

    package func reopen(world: URL, client: URL, packs: [URL]) -> Bool {
        guard let request, let executable,
            request.matches(WorldAtlasRequest(world: world, client: client, packs: packs, cache: request.cache, quotaBytes: request.quotaBytes))
        else { return false }
        open(request, executable: executable)
        return true
    }

    private func begin(_ request: WorldAtlasRequest, executable: URL) {
        let changed = self.request?.world != request.world
        cancel()
        let control = WorldAtlasProcess.Control()
        worker = control
        self.request = request
        self.executable = executable
        running = true
        paused = false
        stopped = false
        preparationFailure = nil
        imageFailure = nil
        pointFailure = nil
        manifest = nil
        statistics = nil
        overviews = []
        if changed {
            footprint = nil
            publishImages([:], source: nil)
            imageLease = nil
            index = nil
            available = []
            needsFit = true
        }
        progress = WorldAtlasProgress(phase: .checking, completed: 0, total: nil)
        work.start { [weak self] ticket in
            do {
                let previous = try? await Task.detached(priority: .utility) { try WorldAtlasCache.latest(root: request.cache, world: request.world) }.value
                if let self {
                    guard work.accepts(ticket) else { return }
                    if let previous {
                        index = WorldAtlasIndex(
                            sourceKey: previous.sourceKey, level: previous.level, side: previous.side,
                            bounds: previous.bounds, columns: previous.columns, totalTiles: previous.tiles.count)
                        available = Set(previous.tiles)
                        fitIfNeeded()
                        requestImages()
                    }
                } else {
                    return
                }
                for try await event in WorldAtlasProcess.events(request: request, executable: executable, control: control) {
                    guard let self, work.accepts(ticket) else { return }
                    switch event {
                    case .progress(let value): progress = value
                    case .footprint(let value):
                        footprint = value
                        fitIfNeeded()
                    case .overview(let value):
                        guard value.sourceKey == index?.sourceKey else { throw WorldError.invalid("The partial atlas colors belong to another source") }
                        overviews.removeAll { $0.step == value.step }
                        overviews.append(value)
                        overviews.sort { $0.step > $1.step }
                        if overviews.count > 4 { overviews.remove(at: 1) }
                    case .indexed(let value):
                        if index?.sourceKey != value.sourceKey {
                            available = []
                            imageRequest = nil
                            imageLevel = nil
                        }
                        index = value
                        fitIfNeeded()
                    case .tile(let key):
                        if imageRequest?.keys.contains(key) == true {
                            demand &+= 1
                            imageRequest = nil
                        }
                        if let source = index?.sourceKey { await store.invalidate(key, source: source) }
                        guard work.accepts(ticket) else { return }
                        available.insert(key)
                        requestImages()
                    case .statistics(let value): statistics = value
                    case .completed(let value):
                        index = WorldAtlasIndex(
                            sourceKey: value.sourceKey, level: value.level, side: value.side,
                            bounds: value.bounds, columns: value.columns, totalTiles: value.tiles.count)
                        manifest = value
                        available = Set(value.tiles)
                        fitIfNeeded()
                        requestImages()
                        for entry in value.issues { issue?("World atlas · \(entry.phase) · \(entry.location): \(entry.reason)") }
                    case .failed(let message): preparationFailure = message
                    }
                }
                guard let self, work.accepts(ticket) else { return }
                running = false
                paused = false
                progress = nil
                if let preparationFailure { issue?(preparationFailure) }
            } catch is CancellationError {
                guard let self, work.accepts(ticket) else { return }
                running = false
                paused = false
                stopped = true
                worker = nil
            } catch {
                guard let self, work.accepts(ticket) else { return }
                running = false
                paused = false
                preparationFailure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }
    package func refresh() {
        guard let request, let executable else { return }
        begin(request, executable: executable)
    }
    package func pause() {
        guard running, !paused else { return }
        paused = true
        loading.cancel()
        imageRequest = nil
        demand &+= 1
        worker?.setPaused(true)
    }
    package func resume() {
        if paused {
            paused = false
            worker?.setPaused(false)
        }
        if manifest != nil, !running, preparationFailure == nil { stopped = false }
        requestImages()
    }
    package func cancel() {
        worker?.cancel()
        worker = nil
        work.cancel()
        loading.cancel()
        imageRequest = nil
        imageLevel = nil
        demand &+= 1
        if running { stopped = true }
        running = false
        paused = false
    }
    package func retire() {
        cancel()
        publishImages([:], source: nil)
        imageLease = nil
        available = []
        index = nil
        footprint = nil
        overviews = []
        manifest = nil
        statistics = nil
        progress = nil
        preparationFailure = nil
        imageFailure = nil
        stopped = false
        request = nil
        executable = nil
        Task { await store.clear() }
    }
    package func clearCache() {
        guard let request else { return }
        let imageLoading = loading.task
        cancel()
        publishImages([:], source: nil)
        imageLease = nil
        available = []
        index = nil
        footprint = nil
        overviews = []
        manifest = nil
        statistics = nil
        progress = nil
        preparationFailure = nil
        imageFailure = nil
        pointFailure = nil
        stopped = false
        needsFit = true
        work.start { [weak self] ticket in
            guard let self else { return }
            do {
                await imageLoading?.value
                guard work.accepts(ticket) else { return }
                try await WorldAtlasProcess.clearCache(request)
                guard work.accepts(ticket) else { return }
                await store.clear()
            } catch is CancellationError {
            } catch {
                guard work.accepts(ticket) else { return }
                preparationFailure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }
    package func resize(_ size: SIMD2<Double>, displayScale: Double = 1) {
        guard size.x.isFinite, size.y.isFinite, size.x > 0, size.y > 0, displayScale.isFinite, displayScale > 0 else { return }
        self.size = size
        self.displayScale = displayScale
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
        guard !paused else { return }
        await work.wait()
        await loading.wait()
    }

    private func fitIfNeeded() {
        guard needsFit, size.x > 32, size.y > 32, let bounds = index?.bounds ?? footprint?.bounds else { return }
        viewport.fit(bounds: bounds, size: size)
        needsFit = false
    }
    private func requestImages() {
        guard !paused, let request, let index, !available.isEmpty else { return }
        let source = index.sourceKey
        let plan = WorldAtlasTilePlan(available: tileLevels, viewport: viewport, size: size, displayScale: displayScale, previousLevel: imageLevel)
        imageLevel = plan.level
        let targetKeys = Set(plan.keys)
        guard imageRequest?.source != source || imageRequest?.keys != targetKeys else { return }
        imageRequest = (source, targetKeys)
        demand &+= 1
        let demand = demand
        let lease = imageSource == source ? imageLease : nil
        let retained =
            imageSource == source
            ? Dictionary(uniqueKeysWithValues: images.sorted { $0.key.level > $1.key.level }.prefix(64).map { ($0.key, $0.value) }) : [:]
        let fallback = retained.isEmpty ? plan.fallback : []
        let keys = fallback + plan.keys
        loading.start(coalescing: true) { [weak self] ticket in
            guard let self else { return }
            let delivery = ImageDelivery(retained)
            do {
                let result = try await store.loadProgressively(keys, root: request.cache, source: source, world: request.world, retaining: lease) {
                    [weak self] batch, lease in
                    guard let self, self.loading.accepts(ticket), self.demand == demand, self.index?.sourceKey == source else { throw CancellationError() }
                    delivery.values.merge(batch) { _, new in new }
                    self.imageLease = lease
                    self.publishImages(delivery.values, source: source)
                }
                guard loading.accepts(ticket), self.demand == demand, self.index?.sourceKey == source else { return }
                publishImages(result.filter { targetKeys.contains($0.key) }, source: source)
                imageFailure = nil
            } catch is CancellationError {
            } catch {
                guard loading.accepts(ticket), self.demand == demand else { return }
                imageRequest = nil
                imageFailure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }

    private func publishImages(_ next: [AtlasTileKey: WorldAtlasImage], source: String?) {
        if images.count != next.count || next.contains(where: { images[$0.key]?.id != $0.value.id }) {
            images = next
            imageRevision &+= 1
        }
        imageSource = source
    }
}
