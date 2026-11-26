import Assets
import AtlasCore
import Foundation
import WorldModel

actor WorldAtlasRefinement {
    private enum Obsolete: Error { case viewport }
    private let catalog: AtlasCatalog
    private let source: WorldAtlasSource
    private let materials: MaterialLibrary
    private let cache: WorldAtlasCache
    private let store: AtlasTileStore
    private let demand: WorldAtlasDemandSource?
    private let publish: @Sendable (WorldAtlasEvent) -> Void
    private let level: Int
    private let limit: Int
    private var order: [AtlasTileKey]
    private var fingerprints: [String: String]
    private var validated = Set<AtlasTileKey>()
    private var base: WorldAtlasManifest?
    private var issues: [AtlasIssue] = []

    init(
        catalog: AtlasCatalog, source: WorldAtlasSource, materials: MaterialLibrary, cache: WorldAtlasCache, store: AtlasTileStore,
        demand: WorldAtlasDemandSource?, previous: WorldAtlasManifest?, limit: Int, publish: @escaping @Sendable (WorldAtlasEvent) -> Void
    ) {
        self.catalog = catalog
        self.source = source
        self.materials = materials
        self.cache = cache
        self.store = store
        self.demand = demand
        self.publish = publish
        level = catalog.jobs.first?.key.level ?? 2
        self.limit = limit
        order = previous?.tiles.filter { $0.level < catalog.jobs[0].key.level } ?? []
        fingerprints = previous?.tileFingerprints ?? [:]
    }

    func service() async throws -> Bool {
        try Task.checkCancellation()
        guard let demand, let view = demand.current, view.level < level else { return false }
        let requested = Array(view.keys.prefix(limit))
        validated.formIntersection(Set(requested).union(order))
        guard let key = requested.first(where: { !validated.contains($0) }) else { return false }
        guard let selected = try catalog.selecting(key) else {
            validated.insert(key)
            return true
        }
        let columns = selected.jobs[0].columns
        if let tile = try? store.read(key), tile.columns == columns.count, tile.failed == 0 {
            report(tile.issues)
            validated.insert(key)
            order.removeAll { $0 == key }
            order.append(key)
            publish(.tile(key))
            return true
        }
        let evicted = Array(order.filter { !requested.contains($0) }.prefix(max(0, order.count + 1 - limit)))
        if !evicted.isEmpty {
            order.removeAll { evicted.contains($0) }
            validated.subtract(evicted)
            publish(.removed(evicted))
            try cache.discard(evicted)
            for key in evicted { fingerprints[key.name] = nil }
        }
        var names = Set<String>()
        for column in columns {
            names.insert("r.\(floorDiv(column.x, 32)).\(floorDiv(column.z, 32)).mca")
            let external = "c.\(column.x).\(column.z).mcc"
            names.insert(external)
        }
        let check: @Sendable () throws -> Void = {
            try Task.checkCancellation()
            guard let current = demand.current, current == view || current.keys.contains(key) else { throw Obsolete.viewport }
        }
        do {
            try source.verify(names: names, check: check)
            let result = try await AtlasBuilder.build(
                world: base?.world ?? source.files[0].deletingLastPathComponent().deletingLastPathComponent(),
                catalog: selected, materials: materials, store: store, workers: 1, reuse: true, partialInterval: 0.25,
                priority: { AtlasPriority { view.priority($0) } }, service: { try check() }
            ) { [publish] done, total in publish(.progress(.init(phase: .refining, completed: done, total: total))) }
            try source.verify(names: names, check: check)
            report(result.tiles.flatMap(\.issues))
        } catch is Obsolete {
            try cache.discard([key])
            order.removeAll { $0 == key }
            fingerprints[key.name] = nil
            publish(.removed([key]))
            if let base { _ = try complete(base) }
            publish(.progress(.init(phase: .refining, completed: 0, total: 0)))
            return true
        } catch {
            try? cache.discard([key])
            throw error
        }
        validated.insert(key)
        order.removeAll { $0 == key }
        order.append(key)
        fingerprints.merge(try WorldAtlasWorker.tileFingerprints(source: source, catalog: selected, materials: materials)) { _, new in new }
        publish(.tile(key))
        if let base { _ = try complete(base) }
        return true
    }

    func complete(_ manifest: WorldAtlasManifest) throws -> WorldAtlasManifest {
        base = manifest
        let tiles = manifest.tiles.filter { $0.level >= level } + order
        var hashes = manifest.tileFingerprints ?? [:]
        for key in order { hashes[key.name] = fingerprints[key.name] }
        let result = WorldAtlasManifest(
            world: manifest.world, sourceFingerprint: manifest.sourceFingerprint, sourceKey: manifest.sourceKey,
            level: manifest.level, bounds: manifest.bounds, tiles: tiles, columns: manifest.columns, notGenerated: manifest.notGenerated,
            failed: manifest.failed, issues: Array((manifest.issues + issues).prefix(128)), created: manifest.created, tileFingerprints: hashes,
            materialFingerprint: manifest.materialFingerprint)
        try cache.save(result)
        publish(.completed(result))
        return result
    }

    private func report(_ entries: [AtlasIssue]) {
        for entry in entries where issues.count < 128 {
            issues.append(entry)
            publish(.issue(entry))
        }
    }
}
