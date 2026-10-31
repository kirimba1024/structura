import Assets
import AtlasCore
import Darwin
import Foundation
import WorldModel

package enum WorldAtlasWorker {
    package static func build(
        _ request: WorldAtlasRequest, materials: MaterialLibrary,
        publish: @escaping @Sendable (WorldAtlasEvent) -> Void = { _ in }
    ) async throws -> WorldAtlasManifest {
        let preparation = try prepare(request, publish: publish)
        return try await build(request, materials: materials, preparation: preparation, publish: publish)
    }

    private struct Preparation: Sendable {
        let source: WorldAtlasSource
        let catalog: AtlasCatalog
    }

    private static func prepare(_ request: WorldAtlasRequest, publish: @Sendable (WorldAtlasEvent) -> Void) throws -> Preparation {
        try request.validate()
        let check: @Sendable () throws -> Void = { try Task.checkCancellation() }
        publish(.progress(WorldAtlasProgress(phase: .checking, completed: 0, total: nil)))
        let source = try WorldAtlasSource.read(world: request.world, check: check) { done, total in
            publish(.progress(WorldAtlasProgress(phase: .checking, completed: done, total: total)))
        }
        for file in source.files { try AtlasPaths.requireOutside(request.cache, world: file) }
        publish(.progress(WorldAtlasProgress(phase: .catalog, completed: 0, total: nil)))
        var level = 2
        var catalog = try AtlasCatalog.read(world: request.world, level: level, side: 256, check: check)
        while estimatedBytes(catalog: catalog) > request.quotaBytes / 2, level < 16 {
            level += 1
            catalog = try catalog.coarsened(to: level, check: check)
        }
        guard estimatedBytes(catalog: catalog) <= request.quotaBytes / 2 else {
            throw WorldError.invalid("The saved world's overview exceeds the atlas storage budget")
        }
        publish(.footprint(try AtlasFootprint(catalog: catalog, check: check)))
        return Preparation(source: source, catalog: catalog)
    }

    private static func build(
        _ request: WorldAtlasRequest, materials: MaterialLibrary, preparation: Preparation,
        publish: @escaping @Sendable (WorldAtlasEvent) -> Void
    ) async throws -> WorldAtlasManifest {
        let check: @Sendable () throws -> Void = { try Task.checkCancellation() }
        let source = preparation.source
        let catalog = preparation.catalog
        guard let level = catalog.jobs.first?.key.level else { throw WorldError.invalid("No saved terrain chunks were indexed") }
        let sourceKey = AtlasBuilder.sourceKey(inputFingerprint: source.fingerprint, materials: materials, limit: nil)
        let cache = try WorldAtlasCache(root: request.cache,world: request.world,limit: request.quotaBytes,sourceKey: sourceKey)
        let index = WorldAtlasIndex(
            sourceKey: sourceKey, level: level, side: 256, bounds: catalog.bounds, columns: catalog.columns, totalTiles: catalog.jobs.count)
        try index.validate()
        publish(.indexed(index))
        let store = try AtlasTileStore(directory: request.cache, sourceKey: sourceKey, world: request.world, willWrite: { try cache.reserve($0, at: $1) })
        let overview = try AtlasOverviewBuilder(bounds: catalog.bounds,columns: catalog.columns,sourceKey: sourceKey)
        let result = try await AtlasBuilder.build(
            world: request.world, catalog: catalog, materials: materials, store: store, workers: 1,
            reuse: true, partialInterval: 1, published: { publish(.tile($0.key)) },colors: { publish(.overview(try overview.replace($0))) }
        ) { done, total in
            publish(.progress(WorldAtlasProgress(phase: done == total ? .finishing : .building, completed: done, total: total)))
        }
        publish(.statistics(WorldAtlasStatistics(result)))
        publish(.progress(WorldAtlasProgress(phase: .checking, completed: 0, total: nil)))
        let after = try WorldAtlasSource.read(world: request.world, check: check)
        guard source == after else { throw WorldAtlasSource.changed() }
        let issues = (catalog.issues + result.tiles.flatMap(\.issues)).prefix(128)
        let manifest = WorldAtlasManifest(
            version: WorldAtlasManifest.format, world: request.world, sourceFingerprint: source.fingerprint,
            sourceKey: sourceKey, level: level, side: 256, bounds: catalog.bounds, tiles: (result.tiles + result.parentTiles).map(\.key),
            columns: result.tiles.reduce(0) { $0 + $1.columns }, notGenerated: result.tiles.reduce(0) { $0 + $1.notGenerated },
            failed: result.tiles.reduce(0) { $0 + $1.failed }, issues: Array(issues), created: Date())
        try cache.save(manifest)
        publish(.completed(manifest))
        return manifest
    }

    package static func run(requestFile: URL) async -> Int32 {
        let output = Output()
        do {
            let handle = try FileHandle(forReadingFrom: requestFile)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 65_537) ?? Data()
            guard data.count <= 65_536 else { throw WorldError.invalid("The world atlas request exceeds its limit") }
            let request = try JSONDecoder().decode(WorldAtlasRequest.self, from: data)
            try request.validate()
            let task = Task.detached(priority: .utility) {
                let preparation = try prepare(request, publish: { output.send($0) })
                output.send(.progress(WorldAtlasProgress(phase: .resources, completed: 0, total: nil)))
                let materials = try MaterialLibrary.load(from: request.client, packs: request.packs) { step in
                    try Task.checkCancellation()
                    output.send(.progress(WorldAtlasProgress(phase: .resources, completed: step.completed, total: step.total)))
                }
                return try await build(request, materials: materials, preparation: preparation, publish: { output.send($0) })
            }
            signal(SIGTERM, SIG_IGN)
            signal(SIGINT, SIG_IGN)
            let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
            let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
            term.setEventHandler { @Sendable in task.cancel() }
            interrupt.setEventHandler { @Sendable in task.cancel() }
            term.resume()
            interrupt.resume()
            defer {
                term.cancel()
                interrupt.cancel()
            }
            _ = try await task.value
            return 0
        } catch is CancellationError { return 130 } catch {
            output.send(.failed(error.localizedDescription))
            return 1
        }
    }

    private static func estimatedBytes(catalog: AtlasCatalog) -> Int {
        guard let first = catalog.jobs.first else { return 0 }
        let span = max(catalog.bounds[2] - catalog.bounds[0] + 1, catalog.bounds[3] - catalog.bounds[1] + 1)
        let maximum = min(16, max(first.key.level, Int(ceil(log2(Double(span) / Double(first.key.side))))))
        var keys = Set(catalog.jobs.map(\.key))
        var count = keys.count
        if maximum > first.key.level {
            for level in (first.key.level + 1)...maximum {
                keys = Set(keys.compactMap { try? AtlasTileKey(x: floorDiv($0.x, 2), z: floorDiv($0.z, 2), level: level, side: first.key.side) })
                count += keys.count
            }
        }
        return count * 3_000_000
    }

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var lastProgress = 0.0
        private var lastPhase: WorldAtlasProgress.Phase?
        func send(_ event: WorldAtlasEvent) {
            lock.withLock {
                if case .progress(let progress) = event {
                    let now = ProcessInfo.processInfo.systemUptime
                    guard lastPhase != progress.phase || now - lastProgress >= 0.1 else { return }
                    lastProgress = now
                    lastPhase = progress.phase
                }
                guard let data = try? JSONEncoder().encode(event) else { return }
                FileHandle.standardOutput.write(Data("STRUCTURA_ATLAS ".utf8) + data + Data([10]))
            }
        }
    }
}
