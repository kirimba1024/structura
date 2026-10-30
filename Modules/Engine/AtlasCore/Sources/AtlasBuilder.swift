import Assets
import CryptoKit
import Foundation
import WorldFiles
import WorldModel

package struct AtlasTileRecord: Codable, Sendable {
    package let key: AtlasTileKey
    package let file: String
    package let cached: Bool
    package let columns: Int
    package let decoded: Int
    package let notGenerated: Int
    package let failed: Int
    package let knownSourceCells: UInt64
    package let sourceBytes: Int
    package let readSeconds: Double
    package let cacheReadSeconds: Double
    package let sectionsDecoded: Int
    package let sectionDecodeSeconds: Double
    package let decodeSeconds: Double
    package let surfaceSeconds: Double
    package let writeSeconds: Double
    package let issues: [AtlasIssue]
}

package struct AtlasBuildResult: Codable, Sendable {
    package let tiles: [AtlasTileRecord]
    package let firstTerrainSeconds: Double?
    package let wallSeconds: Double
    package let pyramidSeconds: Double
    package let parentTiles: [AtlasTileRecord]
    package let appearancesBuilt: Int
    package let patternsBuilt: Int
    package let patternHits: Int
    package let limitations: [String]
}

package enum AtlasBuilder {
    package static func build(
        world: URL, catalog: AtlasCatalog, materials: MaterialLibrary, store: AtlasTileStore,
        workers: Int, reuse: Bool, limit: Int? = nil,
        published: @escaping @Sendable (AtlasTileRecord) -> Void = { _ in },
        progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> AtlasBuildResult {
        guard (1...4).contains(workers), limit.map({ $0 > 0 }) ?? true else { throw WorldError.invalid("Invalid atlas worker count or column limit") }
        let started = ProcessInfo.processInfo.systemUptime
        var remaining = limit ?? Int.max
        let jobs = catalog.jobs.compactMap { job -> AtlasJob? in
            guard remaining > 0 else { return nil }
            let columns = Array(job.columns.prefix(remaining))
            remaining -= columns.count
            return AtlasJob(key: job.key, columns: columns)
        }
        let collected = AtlasCollection(total: jobs.count, started: started, published: published, progress: progress)
        let stats = try await withThrowingTaskGroup(of: AtlasWorkerStatistics.self) { group in
            for worker in 0..<min(workers, jobs.count) {
                group.addTask {
                    let raster = AtlasSurfaceRaster(materials: materials)
                    for index in stride(from: worker, to: jobs.count, by: workers) {
                        try Task.checkCancellation()
                        let record = try Self.tile(jobs[index], world: world, raster: raster, store: store, reuse: reuse)
                        await collected.accept(record)
                    }
                    return AtlasWorkerStatistics(
                        appearances: raster.appearancesBuilt, patterns: raster.patternsBuilt,
                        hits: raster.patternHits, limitations: Array(raster.limitations))
                }
            }
            var result: [AtlasWorkerStatistics] = []
            for try await item in group { result.append(item) }
            return result
        }
        let snapshot = await collected.snapshot()
        let baseSeconds = ProcessInfo.processInfo.systemUptime - started
        let parentStart = ProcessInfo.processInfo.systemUptime
        let parents = try pyramid(snapshot.0, catalog: catalog, store: store, reuse: reuse)
        return AtlasBuildResult(
            tiles: snapshot.0.sorted { $0.key < $1.key }, firstTerrainSeconds: snapshot.1,
            wallSeconds: baseSeconds, pyramidSeconds: ProcessInfo.processInfo.systemUptime - parentStart, parentTiles: parents,
            appearancesBuilt: stats.reduce(0) { $0 + $1.appearances }, patternsBuilt: stats.reduce(0) { $0 + $1.patterns },
            patternHits: stats.reduce(0) { $0 + $1.hits }, limitations: Set(stats.flatMap(\.limitations)).sorted())
    }

    package static func sourceKey(inputFingerprint: String, materials: MaterialLibrary, limit: Int?) -> String {
        var hash = SHA256()
        hash.update(data: Data("atlas-prototype-3:format-\(AtlasTile.format):\(inputFingerprint):\(limit ?? -1)".utf8))
        hash.update(data: materials.fingerprint)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func pyramid(_ records: [AtlasTileRecord], catalog: AtlasCatalog, store: AtlasTileStore, reuse: Bool) throws -> [AtlasTileRecord] {
        guard let first = records.first else { return [] }
        let span = max(catalog.bounds[2] - catalog.bounds[0] + 1, catalog.bounds[3] - catalog.bounds[1] + 1)
        let maximum = min(16, max(first.key.level, Int(ceil(log2(Double(span) / Double(first.key.side))))))
        var current = records
        var parents: [AtlasTileRecord] = []
        guard maximum > first.key.level else { return [] }
        for level in (first.key.level + 1)...maximum {
            var groups: [AtlasTileKey: [AtlasTileRecord]] = [:]
            for child in current {
                let key = try AtlasTileKey(x: floorDiv(child.key.x, 2), z: floorDiv(child.key.z, 2), level: level, side: first.key.side)
                groups[key, default: []].append(child)
            }
            var next: [AtlasTileRecord] = []
            for key in groups.keys.sorted() {
                try Task.checkCancellation()
                let at = ProcessInfo.processInfo.systemUptime
                let children = groups[key]!
                let cached = reuse ? try? store.read(key) : nil
                let tile: AtlasTile
                if let cached {
                    tile = cached
                } else {
                    var accumulator = AtlasTileAccumulator(key: key)
                    for child in children {
                        guard let value = try store.read(child.key) else { throw WorldError.invalid("Atlas pyramid child disappeared") }
                        try accumulator.add(value)
                    }
                    tile = accumulator.finish(
                        sourceKey: store.sourceKey, columns: children.reduce(0) { $0 + $1.columns },
                        notGenerated: children.reduce(0) { $0 + $1.notGenerated }, failed: children.reduce(0) { $0 + $1.failed })
                    try store.write(tile)
                }
                next.append(
                    AtlasTileRecord(
                        key: key, file: store.file(key).path, cached: cached != nil, columns: tile.columns, decoded: 0,
                        notGenerated: tile.notGenerated, failed: tile.failed, knownSourceCells: tile.knownSourceCells,
                        sourceBytes: 0, readSeconds: 0, cacheReadSeconds: cached == nil ? 0 : ProcessInfo.processInfo.systemUptime - at,
                        sectionsDecoded: 0, sectionDecodeSeconds: 0, decodeSeconds: 0, surfaceSeconds: 0,
                        writeSeconds: ProcessInfo.processInfo.systemUptime - at, issues: []))
            }
            parents += next
            current = next
        }
        return parents
    }

    private static func tile(_ job: AtlasJob, world: URL, raster: AtlasSurfaceRaster, store: AtlasTileStore, reuse: Bool) throws -> AtlasTileRecord {
        var issues: [AtlasIssue] = []
        if reuse {
            let at = ProcessInfo.processInfo.systemUptime
            do {
                if let tile = try store.read(job.key) {
                    return AtlasTileRecord(
                        key: job.key, file: store.file(job.key).path, cached: true, columns: tile.columns, decoded: 0,
                        notGenerated: tile.notGenerated, failed: tile.failed, knownSourceCells: tile.knownSourceCells,
                        sourceBytes: 0, readSeconds: 0, cacheReadSeconds: ProcessInfo.processInfo.systemUptime - at,
                        sectionsDecoded: 0, sectionDecodeSeconds: 0, decodeSeconds: 0, surfaceSeconds: 0, writeSeconds: 0, issues: tile.issues)
                }
            } catch { issues.append(AtlasIssue(error, phase: "cache", location: job.key.name)) }
        }
        let reader = AnvilReader(world: world)
        var accumulator = AtlasTileAccumulator(key: job.key)
        var decoded = 0
        var notGenerated = 0
        var failed = 0
        var bytes = 0
        var read = 0.0
        var decode = 0.0
        var surface = 0.0
        var sectionsDecoded = 0
        var sectionDecode = 0.0
        for address in job.columns {
            try Task.checkCancellation()
            do {
                try autoreleasepool {
                    let source = try timed(&read) { try reader.source(address) }
                    guard let source else { throw WorldError.invalid("Catalogued chunk disappeared during the atlas read") }
                    bytes += source.payload.count
                    let column = try timed(&decode) { try AtlasTerrainSource(source, address: address) }
                    try timed(&surface) {
                        let result = try raster.render(column, check: { try Task.checkCancellation() })
                        try accumulator.add(result, at: address)
                    }
                    sectionsDecoded += column.decodedSections
                    sectionDecode += column.sectionDecodeSeconds
                    decoded += 1
                }
            } catch WorldError.notGenerated { notGenerated += 1 } catch is CancellationError { throw CancellationError() } catch {
                failed += 1
                if issues.count < 64 { issues.append(AtlasIssue(error, phase: "terrain", location: "\(address.x),\(address.z)")) }
            }
        }
        try Task.checkCancellation()
        let at = ProcessInfo.processInfo.systemUptime
        let tile = accumulator.finish(sourceKey: store.sourceKey, columns: job.columns.count, notGenerated: notGenerated, failed: failed, issues: issues)
        try store.write(tile)
        return AtlasTileRecord(
            key: job.key, file: store.file(job.key).path, cached: false, columns: job.columns.count, decoded: decoded,
            notGenerated: notGenerated, failed: failed, knownSourceCells: tile.knownSourceCells, sourceBytes: bytes,
            readSeconds: read, cacheReadSeconds: 0, sectionsDecoded: sectionsDecoded, sectionDecodeSeconds: sectionDecode,
            decodeSeconds: decode, surfaceSeconds: surface, writeSeconds: ProcessInfo.processInfo.systemUptime - at,
            issues: issues)
    }

    private static func timed<T>(_ seconds: inout Double, _ operation: () throws -> T) rethrows -> T {
        let at = ProcessInfo.processInfo.systemUptime
        defer { seconds += ProcessInfo.processInfo.systemUptime - at }
        return try operation()
    }
}

private struct AtlasWorkerStatistics: Sendable {
    let appearances: Int
    let patterns: Int
    let hits: Int
    let limitations: [String]
}

private actor AtlasCollection {
    let total: Int
    let started: Double
    let published: @Sendable (AtlasTileRecord) -> Void
    let progress: @Sendable (Int, Int) -> Void
    var records: [AtlasTileRecord] = []
    var first: Double?
    init(total: Int, started: Double, published: @escaping @Sendable (AtlasTileRecord) -> Void, progress: @escaping @Sendable (Int, Int) -> Void) {
        self.total = total
        self.started = started
        self.published = published
        self.progress = progress
    }
    func accept(_ record: AtlasTileRecord) {
        records.append(record)
        if first == nil, record.knownSourceCells > 0 { first = ProcessInfo.processInfo.systemUptime - started }
        published(record)
        progress(records.count, total)
    }
    func snapshot() -> ([AtlasTileRecord], Double?) { (records, first) }
}
