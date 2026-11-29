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
    package static func seedOverview(
        _ overview: AtlasOverviewBuilder, world: URL, catalog: AtlasCatalog, materials: MaterialLibrary,
        issue: (AtlasIssue) -> Void
    ) throws -> AtlasOverview? {
        let raster = AtlasSurfaceRaster(materials: materials)
        let reader = AnvilReader(world: world)
        var issues = 0
        return try overview.seed(from: catalog.jobs.lazy.flatMap(\.columns)) { address in
            do {
                guard let source = try reader.source(address) else { throw WorldError.invalid("Catalogued chunk disappeared during the atlas read") }
                return try raster.render(AtlasTerrainSource(source, address: address), check: { try Task.checkCancellation() })
            } catch WorldError.notGenerated {
                return nil
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if issues < 16 { issue(AtlasIssue(error, phase: "terrain", location: "\(address.x),\(address.z)")) }
                issues += 1
                return nil
            }
        }
    }

    package static func build(
        world: URL, catalog: AtlasCatalog, materials: MaterialLibrary, store: AtlasTileStore,
        workers: Int, reuse: Bool, limit: Int? = nil, partialInterval: Double? = nil,
        published: @escaping @Sendable (AtlasTileRecord) -> Void = { _ in },
        colors: @escaping @Sendable (AtlasTile) throws -> Void = { _ in },
        priority: (@Sendable () -> AtlasPriority)? = nil,
        focus: (@Sendable () -> SIMD2<Double>?)? = nil,
        service: (@Sendable () async throws -> Void)? = nil,
        progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> AtlasBuildResult {
        guard (1...4).contains(workers), limit.map({ $0 > 0 }) ?? true,
            partialInterval.map({ $0.isFinite && $0 >= 0.1 }) ?? true
        else { throw WorldError.invalid("Invalid atlas worker count, column limit or publication interval") }
        let started = ProcessInfo.processInfo.systemUptime
        var remaining = limit ?? Int.max
        let jobs = catalog.jobs.compactMap { job -> AtlasJob? in
            guard remaining > 0 else { return nil }
            let columns = Array(job.columns.prefix(remaining))
            remaining -= columns.count
            return AtlasJob(key: job.key, columns: columns)
        }
        let keys = priority == nil ? [] : jobs.map(\.key)
        let collected = AtlasCollection(
            total: jobs.count, totalColumns: jobs.reduce(0) { $0 + $1.columns.count }, progressive: partialInterval != nil, started: started,
            published: published, progress: progress)
        let stats = try await withThrowingTaskGroup(of: AtlasWorkerStatistics.self) { group in
            for worker in 0..<min(workers, jobs.count) {
                group.addTask {
                    let raster = AtlasSurfaceRaster(materials: materials)
                    let reader = AnvilReader(world: world)
                    let assigned = Array(stride(from: worker, to: jobs.count, by: workers))
                    let side = jobs.first?.key.side ?? 256
                    let activeLimit =
                        partialInterval == nil ? 1 : max(1, (128 << 20) / (AtlasTileAccumulator.workingBytes(side: side) * workers))
                    var lastPublication = 0.0
                    if let priority {
                        var order = AtlasTileOrder(keys: keys, assigned: assigned)
                        var active: [Int: AtlasTileWork] = [:]
                        while true {
                            try Task.checkCancellation()
                            guard let preferred = order.next(priority()) else { break }
                            let index = active[preferred] == nil && active.count >= activeLimit ? active.keys.min(by: order.precedes)! : preferred
                            let tile: AtlasTileWork
                            if let retained = active[index] {
                                tile = retained
                            } else {
                                tile = try AtlasTileWork(
                                    job: jobs[index], store: store, reuse: reuse, progressive: partialInterval != nil, compact: true, center: focus?(),
                                    colors: colors)
                                active[index] = tile
                            }
                            if worker == 0 { try await service?() }
                            let count = try tile.advance(partialInterval == nil ? Int.max : 16, reader: reader, raster: raster)
                            await collected.advance(count)
                            if tile.complete || !tile.published
                                || tile.hasUnpublishedColumns && ProcessInfo.processInfo.systemUptime - lastPublication >= (partialInterval ?? .infinity)
                            {
                                await collected.accept(try tile.publish(), complete: tile.complete)
                                lastPublication = ProcessInfo.processInfo.systemUptime
                            }
                            if tile.complete {
                                active[index] = nil
                                order.remove(index)
                            }
                        }
                    } else {
                        var pending = partialInterval == nil ? assigned : try Self.distributed(assigned)
                        while !pending.isEmpty {
                            let selected = Array(pending.prefix(activeLimit))
                            pending.removeFirst(selected.count)
                            let active = try selected.map {
                                try AtlasTileWork(
                                    job: jobs[$0], store: store, reuse: reuse, progressive: partialInterval != nil, compact: false, center: focus?(),
                                    colors: colors)
                            }
                            var done = Set<Int>()
                            var nextPublication = 0
                            while done.count < active.count {
                                for (index, tile) in active.enumerated() where !done.contains(index) {
                                    try Task.checkCancellation()
                                    if worker == 0 { try await service?() }
                                    let count = try tile.advance(partialInterval == nil ? Int.max : 16, reader: reader, raster: raster)
                                    await collected.advance(count)
                                    if tile.complete || !tile.published {
                                        let record = try tile.publish()
                                        await collected.accept(record, complete: tile.complete)
                                        lastPublication = ProcessInfo.processInfo.systemUptime
                                    }
                                    if tile.complete { done.insert(index) }
                                    if let interval = partialInterval, ProcessInfo.processInfo.systemUptime - lastPublication >= interval {
                                        for offset in 0..<active.count {
                                            let next = (nextPublication + offset) % active.count
                                            let pending = active[next]
                                            guard !done.contains(next), pending.hasUnpublishedColumns else { continue }
                                            let record = try pending.publish()
                                            await collected.accept(record, complete: false)
                                            nextPublication = (next + 1) % active.count
                                            lastPublication = ProcessInfo.processInfo.systemUptime
                                            break
                                        }
                                    }
                                }
                            }
                        }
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

    fileprivate static func spatialOrder(_ columns: [ColumnAddress], key: AtlasTileKey, distributed: Bool = true, center: SIMD2<Double>? = nil) throws
        -> [ColumnAddress]
    {
        if !distributed {
            let center = center ?? SIMD2((Double(key.x) + 0.5) * Double(key.span), (Double(key.z) + 0.5) * Double(key.span))
            func distance(_ address: ColumnAddress) -> Double {
                let dx = Double(address.x * 16 + 8) - center.x
                let dz = Double(address.z * 16 + 8) - center.y
                return dx * dx + dz * dz
            }
            try Task.checkCancellation()
            return columns.sorted { distance($0) == distance($1) ? $0 < $1 : distance($0) < distance($1) }
        }
        let span = key.span / 16
        var visited = 0
        let ordered = try columns.map { address -> (UInt64, ColumnAddress) in
            if visited & 1023 == 0 { try Task.checkCancellation() }
            visited += 1
            let localX = address.x - key.x * span
            let localZ = address.z - key.z * span
            guard (0..<span).contains(localX), (0..<span).contains(localZ) else { throw WorldError.invalid("Column is outside its atlas tile") }
            var x = UInt64(localX)
            var z = UInt64(localZ)
            var code: UInt64 = 0
            var bit = 0
            while x | z != 0 {
                code |= (x & 1) << bit | (z & 1) << (bit + 1)
                x >>= 1
                z >>= 1
                bit += 2
            }
            return (code, address)
        }.sorted { $0.0 < $1.0 }
        return try Self.distributed(ordered.map(\.1))
    }

    private static func distributed<T>(_ values: [T]) throws -> [T] {
        var ranges = [0..<values.count]
        var next = 0
        var result: [T] = []
        result.reserveCapacity(values.count)
        while next < ranges.count {
            if next & 1023 == 0 { try Task.checkCancellation() }
            let range = ranges[next]
            next += 1
            guard !range.isEmpty else { continue }
            let middle = range.lowerBound + range.count / 2
            result.append(values[middle])
            if range.lowerBound < middle { ranges.append(range.lowerBound..<middle) }
            if middle + 1 < range.upperBound { ranges.append(middle + 1..<range.upperBound) }
        }
        return result
    }

    package static func sourceKey(inputFingerprint: String, materials: MaterialLibrary, limit: Int?) -> String {
        var hash = SHA256()
        hash.update(data: Data("atlas-prototype-3:format-\(AtlasTile.format):\(inputFingerprint):\(limit ?? -1)".utf8))
        hash.update(data: materials.atlasFingerprint)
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
                let columns = children.reduce(0) { $0 + $1.columns }
                let reusable = reuse && children.allSatisfy(\.cached)
                let previous = reusable ? try? store.read(key) : nil
                let cached = previous?.columns == columns ? previous : nil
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
                        sourceKey: store.sourceKey, columns: columns,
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

}

private final class AtlasTileWork {
    private let colors: @Sendable (AtlasTile) throws -> Void
    private var job: AtlasJob
    let store: AtlasTileStore
    private var accumulator: AtlasTileAccumulator?
    private var cached: AtlasTileRecord?
    private var issues: [AtlasIssue] = []
    private var decoded = 0
    private var notGenerated = 0
    private var failed = 0
    private var bytes = 0
    private var read = 0.0
    private var decode = 0.0
    private var surface = 0.0
    private var sectionsDecoded = 0
    private var sectionDecode = 0.0
    private var write = 0.0
    private var processed = 0
    private var publishedColumns = 0
    private(set) var published = false
    var complete: Bool { processed == job.columns.count }
    var hasUnpublishedColumns: Bool { processed > publishedColumns }

    init(
        job: AtlasJob, store: AtlasTileStore, reuse: Bool, progressive: Bool, compact: Bool = false, center: SIMD2<Double>? = nil,
        colors: @escaping @Sendable (AtlasTile) throws -> Void
    )
        throws
    {
        self.colors = colors
        self.job = job
        self.store = store
        if reuse {
            let at = ProcessInfo.processInfo.systemUptime
            do {
                if let tile = try store.read(job.key), tile.columns == job.columns.count, tile.failed == 0 {
                    try colors(tile)
                    cached = AtlasTileRecord(
                        key: job.key, file: store.file(job.key).path, cached: true, columns: tile.columns, decoded: 0,
                        notGenerated: tile.notGenerated, failed: tile.failed, knownSourceCells: tile.knownSourceCells,
                        sourceBytes: 0, readSeconds: 0, cacheReadSeconds: ProcessInfo.processInfo.systemUptime - at,
                        sectionsDecoded: 0, sectionDecodeSeconds: 0, decodeSeconds: 0, surfaceSeconds: 0, writeSeconds: 0, issues: tile.issues)
                    return
                }
            } catch { issues.append(AtlasIssue(error, phase: "cache", location: job.key.name)) }
        }
        if progressive {
            self.job = AtlasJob(key: job.key, columns: try AtlasBuilder.spatialOrder(job.columns, key: job.key, distributed: !compact, center: center))
        }
        accumulator = AtlasTileAccumulator(key: job.key)
    }

    func advance(_ count: Int, reader: AnvilReader, raster: AtlasSurfaceRaster) throws -> Int {
        if cached != nil {
            let remaining = job.columns.count - processed
            processed = job.columns.count
            return remaining
        }
        guard var accumulator else { return 0 }
        self.accumulator = nil
        defer { self.accumulator = accumulator }
        let end = processed + min(count, job.columns.count - processed)
        let initial = processed
        while processed < end {
            let address = job.columns[processed]
            try Task.checkCancellation()
            do {
                try autoreleasepool {
                    let source = try Self.timed(&read) { try reader.source(address) }
                    guard let source else { throw WorldError.invalid("Catalogued chunk disappeared during the atlas read") }
                    bytes += source.payload.count
                    let column = try Self.timed(&decode) { try AtlasTerrainSource(source, address: address) }
                    try Self.timed(&surface) {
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
            processed += 1
        }
        return processed - initial
    }

    func publish() throws -> AtlasTileRecord {
        published = true
        publishedColumns = processed
        if let cached { return cached }
        try Task.checkCancellation()
        guard let accumulator else { throw WorldError.invalid("Atlas tile preparation is unavailable") }
        let tile = accumulator.finish(sourceKey: store.sourceKey, columns: processed, notGenerated: notGenerated, failed: failed, issues: issues)
        try Self.timed(&write) { try store.write(tile) }
        try colors(tile)
        return AtlasTileRecord(
            key: job.key, file: store.file(job.key).path, cached: false, columns: tile.columns, decoded: decoded,
            notGenerated: notGenerated, failed: failed, knownSourceCells: tile.knownSourceCells, sourceBytes: bytes,
            readSeconds: read, cacheReadSeconds: 0, sectionsDecoded: sectionsDecoded, sectionDecodeSeconds: sectionDecode,
            decodeSeconds: decode, surfaceSeconds: surface, writeSeconds: write, issues: issues)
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
    let totalColumns: Int
    let progressive: Bool
    let started: Double
    let published: @Sendable (AtlasTileRecord) -> Void
    let progress: @Sendable (Int, Int) -> Void
    var records: [AtlasTileRecord] = []
    var first: Double?
    var processed = 0
    init(
        total: Int, totalColumns: Int, progressive: Bool, started: Double, published: @escaping @Sendable (AtlasTileRecord) -> Void,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) {
        self.total = total
        self.totalColumns = totalColumns
        self.progressive = progressive
        self.started = started
        self.published = published
        self.progress = progress
    }
    func accept(_ record: AtlasTileRecord, complete: Bool = true) {
        if complete { records.append(record) }
        if first == nil, record.knownSourceCells > 0 { first = ProcessInfo.processInfo.systemUptime - started }
        published(record)
        if complete, !progressive { progress(records.count, total) }
    }
    func advance(_ count: Int) {
        processed += count
        if progressive { progress(processed, totalColumns) }
    }
    func snapshot() -> ([AtlasTileRecord], Double?) { (records, first) }
}
