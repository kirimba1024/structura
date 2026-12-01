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
    package private(set) var cacheState: WorldAtlasCacheState?
    package private(set) var refinementProgress: WorldAtlasProgress?
    private var preparationFailure: String?
    private var imageFailure: String?
    private var cacheFailure: String?
    package private(set) var running = false
    package private(set) var paused = false
    package private(set) var stopped = false
    package private(set) var clearingCache = false
    package var pointFailure: String?
    package var viewport = WorldAtlasViewport()
    package var issue: (@MainActor (String) -> Void)?
    @ObservationIgnored private let work = LatestTask()
    @ObservationIgnored private let loading = LatestTask()
    @ObservationIgnored private let store = WorldAtlasImages()
    @ObservationIgnored private var request: WorldAtlasRequest?
    @ObservationIgnored private var executable: URL?
    @ObservationIgnored private var resourceUpdatePending = false
    @ObservationIgnored private var worker: WorldAtlasProcess.Control?
    @ObservationIgnored private var tileLevels: [Int: Set<AtlasTileKey>] = [:]
    @ObservationIgnored private var size = SIMD2<Double>(720, 480)
    @ObservationIgnored private var displayScale = 1.0
    @ObservationIgnored private var needsFit = true
    @ObservationIgnored private var demand: UInt64 = 0
    @ObservationIgnored private var imageSource: String?
    @ObservationIgnored private var imageLease: WorldAtlasCache.Lease?
    @ObservationIgnored private var cancelledImageLoading: Task<Void, Never>?
    @ObservationIgnored private var imageRequest: (source: String, keys: Set<AtlasTileKey>)?
    @ObservationIgnored private var imageLevel: Int?
    @ObservationIgnored private var preparationWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var reportedIssues = Set<String>()

    @MainActor private final class ImageDelivery {
        var values: [AtlasTileKey: WorldAtlasImage]
        init(_ values: [AtlasTileKey: WorldAtlasImage]) { self.values = values }
    }

    package init() {}
    deinit { worker?.cancel() }
    package var overview: AtlasOverview? { overviews.last }
    package var failure: String? { cacheFailure ?? preparationFailure ?? imageFailure }
    package var canNavigate: Bool { (index != nil || footprint != nil) && !clearingCache && !stopped && preparationFailure == nil }
    package var status: String {
        if clearingCache { return "Clearing atlas cache…" }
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
        case .refining: title = "Refining visible terrain"
        }
        if let total = progress.total, total > 0 { return title + " · \(progress.completed.formatted())/\(total.formatted())" }
        return title + "…"
    }

    package func open(_ request: WorldAtlasRequest, executable: URL) {
        if self.request?.matches(request) == true, self.executable == executable {
            if clearingCache { return }
            if preparationFailure == nil, manifest != nil || running && worker?.cancelled == false {
                resume()
                return
            }
        }
        begin(request, executable: executable)
    }

    package func reopen(world: URL, client: URL, packs: [URL], materialFingerprint: Data? = nil) -> Bool {
        guard let request, let executable,
            request.matches(
                WorldAtlasRequest(
                    world: world, client: client, packs: packs, cache: request.cache, quotaBytes: request.quotaBytes,
                    materialFingerprint: materialFingerprint))
        else { return false }
        open(request, executable: executable)
        return true
    }

    package func updateResources(world: URL, client: URL, packs: [URL], materialFingerprint: Data, visible: Bool) {
        guard let request, request.world == world.standardizedFileURL else { return }
        let updated = WorldAtlasRequest(
            world: request.world, client: client, packs: packs, cache: request.cache, quotaBytes: request.quotaBytes,
            interactive: request.interactive == true, materialFingerprint: materialFingerprint)
        let surfaceChanged = request.materialFingerprint != updated.materialFingerprint
        guard surfaceChanged || request.client != updated.client || request.packs != updated.packs else { return }
        self.request = updated
        guard surfaceChanged || manifest == nil && (running || preparationFailure != nil) else { return }
        resourceUpdatePending = true
        guard !clearingCache else { return }
        if visible, !paused {
            refresh()
        } else {
            cancel()
            paused = true
        }
    }

    private func begin(_ request: WorldAtlasRequest, executable: URL) {
        let changed = self.request?.world != request.world
        cancel()
        let control = WorldAtlasProcess.Control()
        worker = control
        control.update(WorldAtlasDemand(viewport: viewport, size: size, displayScale: displayScale))
        self.request = request
        self.executable = executable
        resourceUpdatePending = false
        running = true
        paused = false
        stopped = false
        preparationFailure = nil
        imageFailure = nil
        cacheFailure = nil
        pointFailure = nil
        manifest = nil
        statistics = nil
        cacheState = nil
        refinementProgress = nil
        reportedIssues = []
        overviews = []
        if changed {
            footprint = nil
            publishImages([:], source: nil)
            imageLease = nil
            index = nil
            tileLevels = [:]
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
                        replaceAvailableTiles(with: previous.tiles)
                        fitIfNeeded()
                        requestImages()
                    }
                } else {
                    return
                }
                for try await event in WorldAtlasProcess.events(request: request, executable: executable, control: control) {
                    guard let self, work.accepts(ticket) else { return }
                    switch event {
                    case .progress(let value):
                        if value.phase == .refining { refinementProgress = value.completed == value.total ? nil : value } else { progress = value }
                    case .cache(let value): cacheState = value
                    case .issue(let value): report(value)
                    case .removed(let keys):
                        for key in keys {
                            tileLevels[key.level]?.remove(key)
                            if tileLevels[key.level]?.isEmpty == true { tileLevels.removeValue(forKey: key.level) }
                        }
                        publishImages(images.filter { !keys.contains($0.key) }, source: imageSource)
                        imageRequest = nil
                        demand &+= 1
                        for key in keys {
                            if let source = index?.sourceKey { await store.invalidate(key, source: source) }
                        }
                        guard work.accepts(ticket) else { return }
                        requestImages()
                    case .footprint(let value):
                        footprint = value
                        fitIfNeeded()
                        updateDemand()
                    case .overview(let value):
                        guard value.sourceKey == index?.sourceKey else { throw WorldError.invalid("The partial atlas colors belong to another source") }
                        overviews.removeAll { $0.step == value.step }
                        overviews.append(value)
                        overviews.sort { $0.step > $1.step }
                        if overviews.count > 4 { overviews.remove(at: 1) }
                    case .indexed(let value):
                        if index?.sourceKey != value.sourceKey {
                            tileLevels = [:]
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
                        tileLevels[key.level, default: []].insert(key)
                        requestImages()
                    case .statistics(let value): statistics = value
                    case .completed(let value):
                        index = WorldAtlasIndex(
                            sourceKey: value.sourceKey, level: value.level, side: value.side,
                            bounds: value.bounds, columns: value.columns, totalTiles: value.tiles.count)
                        manifest = value
                        replaceAvailableTiles(with: value.tiles)
                        finishPreparation()
                        fitIfNeeded()
                        requestImages()
                        for entry in value.issues { report(entry) }
                    case .failed(let message): preparationFailure = message
                    }
                }
                guard let self, work.accepts(ticket) else { return }
                finishPreparation()
                paused = false
                if let preparationFailure { issue?(preparationFailure) }
            } catch is CancellationError {
                guard let self, work.accepts(ticket) else { return }
                finishPreparation()
                paused = false
                stopped = true
                worker = nil
            } catch {
                guard let self, work.accepts(ticket) else { return }
                finishPreparation()
                paused = false
                preparationFailure = error.localizedDescription
                issue?(error.localizedDescription)
            }
        }
    }
    package func refresh() {
        guard !clearingCache, let request, let executable else { return }
        begin(request, executable: executable)
    }
    package func pause() {
        guard worker != nil, !paused else { return }
        paused = true
        cancelImageLoading()
        worker?.setPaused(true)
        for waiter in preparationWaiters { waiter.resume() }
        preparationWaiters = []
    }
    package func resume() {
        guard !clearingCache else { return }
        if resourceUpdatePending {
            refresh()
            return
        }
        if let request, let executable, request.interactive == true, manifest != nil, !running, worker?.cancelled != false, preparationFailure == nil,
            cacheFailure == nil
        {
            begin(request, executable: executable)
            return
        }
        if paused {
            paused = false
            worker?.setPaused(false)
        }
        if manifest != nil, !running, preparationFailure == nil { stopped = false }
        updateDemand()
        requestImages()
    }
    package func cancel() {
        worker?.cancel()
        worker = nil
        work.cancel()
        cancelImageLoading()
        imageLevel = nil
        if running { stopped = true }
        finishPreparation()
        paused = false
        clearingCache = false
    }
    package func retire() {
        cancel()
        resetContent()
        request = nil
        executable = nil
        resourceUpdatePending = false
        Task { await store.clear() }
    }
    package func clearCache() {
        guard !clearingCache, let request else { return }
        let previousLevel = imageLevel
        let previousImageRequest = loading.running ? nil : imageRequest
        cancel()
        let imageLoading = cancelledImageLoading
        clearingCache = true
        imageLevel = previousLevel
        cacheFailure = nil
        pointFailure = nil
        work.start { [weak self] ticket in
            guard let self else { return }
            await imageLoading?.value
            guard work.accepts(ticket) else { return }
            let retainedSource = imageLease == nil ? nil : imageSource
            imageLease = nil
            do {
                try await WorldAtlasProcess.clearCache(request)
                guard work.accepts(ticket) else { return }
                resetContent()
                needsFit = true
                await store.clear()
            } catch {
                guard work.accepts(ticket) else { return }
                if let retainedSource {
                    let lease = try? await store.readLease(root: request.cache, source: retainedSource, world: request.world)
                    guard work.accepts(ticket) else { return }
                    imageLease = lease
                }
                imageRequest = previousImageRequest
                if !(error is CancellationError) { cacheFailure = error.localizedDescription }
            }
            guard work.accepts(ticket) else { return }
            clearingCache = false
            requestImages()
            if let cacheFailure { issue?(cacheFailure) }
        }
    }

    private func cancelImageLoading() {
        if let task = loading.task {
            let previous = cancelledImageLoading
            cancelledImageLoading = Task {
                await previous?.value
                await task.value
            }
        }
        loading.cancel()
        imageRequest = nil
        demand &+= 1
    }

    private func resetContent() {
        publishImages([:], source: nil)
        imageLease = nil
        imageLevel = nil
        tileLevels = [:]
        index = nil
        footprint = nil
        overviews = []
        manifest = nil
        statistics = nil
        cacheState = nil
        refinementProgress = nil
        progress = nil
        preparationFailure = nil
        imageFailure = nil
        cacheFailure = nil
        pointFailure = nil
        stopped = false
    }

    package func resize(_ size: SIMD2<Double>, displayScale: Double = 1) {
        guard size.x.isFinite, size.y.isFinite, size.x > 0, size.y > 0, displayScale.isFinite, displayScale > 0 else { return }
        self.size = size
        self.displayScale = displayScale
        fitIfNeeded()
        updateDemand()
        requestImages()
    }
    package func fit() {
        needsFit = true
        fitIfNeeded()
        updateDemand()
        requestImages()
    }
    package func pan(_ delta: SIMD2<Double>) {
        var next = viewport
        next.pan(delta)
        guard next != viewport else { return }
        viewport = next
        updateDemand()
        requestImages()
    }
    package func zoom(_ factor: Double, at point: SIMD2<Double>? = nil) {
        var next = viewport
        next.zoom(factor, at: point ?? size / 2, size: size)
        guard next != viewport else { return }
        viewport = next
        updateDemand()
        requestImages()
    }
    package func surface(at point: SIMD2<Double>) -> BlockPosition? {
        guard canNavigate else { return nil }
        let world = viewport.world(at: point, size: size)
        guard world.x.isFinite, world.y.isFinite, world.x >= Double(WorldLimits.horizontal.lowerBound), world.x <= Double(WorldLimits.horizontal.upperBound),
            world.y >= Double(WorldLimits.horizontal.lowerBound), world.y <= Double(WorldLimits.horizontal.upperBound)
        else { return nil }
        return images.values.sorted { $0.key.level < $1.key.level }.lazy.compactMap { $0.surface(x: Int(floor(world.x)), z: Int(floor(world.y))) }.first
    }

    package func point(at pointer: SIMD2<Double>) -> BlockPosition? {
        guard canNavigate, let bounds = index?.bounds ?? footprint?.bounds else { return nil }
        let point = viewport.world(at: pointer, size: size)
        guard point.x.isFinite, point.y.isFinite, point.x >= Double(bounds[0]), point.y >= Double(bounds[1]),
            point.x < Double(bounds[2]) + 1, point.y < Double(bounds[3]) + 1
        else { return nil }
        return BlockPosition(x: Int(floor(point.x)), y: 0, z: Int(floor(point.y)))
    }

    package func wait() async {
        guard !paused else { return }
        if running { await withCheckedContinuation { preparationWaiters.append($0) } } else if worker == nil { await work.wait() }
        await loading.wait()
    }

    private func finishPreparation() {
        running = false
        progress = nil
        refinementProgress = nil
        for waiter in preparationWaiters { waiter.resume() }
        preparationWaiters = []
    }

    private func updateDemand() {
        worker?.update(WorldAtlasDemand(viewport: viewport, size: size, displayScale: displayScale))
    }

    private func report(_ entry: AtlasIssue) {
        let message = "World atlas · \(entry.phase) · \(entry.location): \(entry.reason)"
        if reportedIssues.count < 128, reportedIssues.insert(message).inserted { issue?(message) }
    }

    private func fitIfNeeded() {
        guard needsFit, size.x > 32, size.y > 32, let bounds = index?.bounds ?? footprint?.bounds else { return }
        viewport.fit(bounds: bounds, size: size)
        needsFit = false
    }

    private func replaceAvailableTiles(with keys: [AtlasTileKey]) {
        tileLevels.removeAll(keepingCapacity: true)
        for key in keys { tileLevels[key.level, default: []].insert(key) }
    }

    private func requestImages() {
        guard !clearingCache, !paused, let request, let index, !tileLevels.isEmpty else { return }
        let source = index.sourceKey
        let plan = WorldAtlasTilePlan(available: tileLevels, viewport: viewport, size: size, displayScale: displayScale, previousLevel: imageLevel)
        imageLevel = plan.level
        let targetKeys = Set(plan.keys + plan.fallback)
        guard imageRequest?.source != source || imageRequest?.keys != targetKeys else { return }
        imageRequest = (source, targetKeys)
        demand &+= 1
        let demand = demand
        let lease = imageSource == source ? imageLease : nil
        let retained =
            imageSource == source
            ? images.filter { targetKeys.contains($0.key) } : [:]
        let keys = plan.fallback + plan.keys
        loading.start(coalescing: true) { [weak self] ticket in
            guard let self else { return }
            let delivery = ImageDelivery(retained)
            do {
                let result = try await store.loadProgressively(
                    keys, root: request.cache, source: source, world: request.world, retaining: lease, baseLevel: index.level
                ) {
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
