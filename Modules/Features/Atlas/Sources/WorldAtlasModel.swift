import AtlasCore
import Foundation
import Minecraft
import WorldModel

package struct WorldAtlasRequest: Codable, Sendable {
    package let token: UUID
    package let world: URL
    package let client: URL
    package let packs: [URL]
    package let cache: URL
    package let quotaBytes: Int
    package let interactive: Bool?
    package let materialFingerprint: Data?

    package init(
        world: URL, client: URL, packs: [URL] = [], cache: URL, quotaBytes: Int = 512 << 20, token: UUID = UUID(), interactive: Bool = false,
        materialFingerprint: Data? = nil
    ) {
        self.token = token
        self.world = world.standardizedFileURL
        self.client = client.standardizedFileURL
        self.packs = packs.map(\.standardizedFileURL)
        self.cache = cache.standardizedFileURL
        self.quotaBytes = quotaBytes
        self.interactive = interactive
        self.materialFingerprint = materialFingerprint
    }

    package func validate() throws {
        guard world.isFileURL, client.isFileURL, cache.isFileURL, packs.count <= 64, packs.allSatisfy(\.isFileURL),
            ((32 << 20)...(2 << 30)).contains(quotaBytes), materialFingerprint.map({ $0.count == 32 }) ?? true
        else { throw WorldError.invalid("Invalid world atlas source or cache limits") }
        try AtlasPaths.requireOutside(cache, world: world)
        try AtlasPaths.requireOutside(cache, world: client)
        for pack in packs { try AtlasPaths.requireOutside(cache, world: pack) }
    }

    package func matches(_ other: Self) -> Bool {
        func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        return path(world) == path(other.world) && path(client) == path(other.client) && packs.map(path) == other.packs.map(path)
            && path(cache) == path(other.cache) && quotaBytes == other.quotaBytes && materialFingerprint == other.materialFingerprint
    }
}

package struct WorldAtlasManifest: Codable, Sendable {
    package static let format = 1
    package let version: Int
    package let world: URL
    package let sourceFingerprint: String
    package let sourceKey: String
    package let level: Int
    package let side: Int
    package let bounds: [Int]
    package let tiles: [AtlasTileKey]
    package let columns: Int
    package let notGenerated: Int
    package let failed: Int
    package let issues: [AtlasIssue]
    package let created: Date
    package let tileFingerprints: [String: String]?
    package let materialFingerprint: String?

    package init(
        version: Int = WorldAtlasManifest.format, world: URL, sourceFingerprint: String, sourceKey: String,
        level: Int, side: Int = 256, bounds: [Int], tiles: [AtlasTileKey], columns: Int, notGenerated: Int = 0,
        failed: Int = 0, issues: [AtlasIssue] = [], created: Date = Date(), tileFingerprints: [String: String]? = nil, materialFingerprint: String? = nil
    ) {
        self.version = version
        self.world = world
        self.sourceFingerprint = sourceFingerprint
        self.sourceKey = sourceKey
        self.level = level
        self.side = side
        self.bounds = bounds
        self.tiles = tiles
        self.columns = columns
        self.notGenerated = notGenerated
        self.failed = failed
        self.issues = issues
        self.created = created
        self.tileFingerprints = tileFingerprints
        self.materialFingerprint = materialFingerprint
    }

    package func validate() throws {
        guard version == Self.format, world.isFileURL, sourceFingerprint.count == 64, sourceFingerprint.allSatisfy(\.isHexDigit),
            sourceKey.count == 64, sourceKey.allSatisfy(\.isHexDigit), (2...16).contains(level), side == 256,
            bounds.count == 4, bounds.allSatisfy({ WorldLimits.horizontal.contains($0) }), bounds[0] <= bounds[2], bounds[1] <= bounds[3],
            !tiles.isEmpty, tiles.count <= 2048, Set(tiles).count == tiles.count, (1...2_000_000).contains(columns),
            (0...columns).contains(notGenerated), (0...columns).contains(failed), notGenerated + failed <= columns, issues.count <= 128
        else { throw WorldError.invalid("Invalid world atlas manifest") }
        if let tileFingerprints {
            let names = Set(tiles.map(\.name))
            guard tileFingerprints.count <= tiles.count,
                tileFingerprints.allSatisfy({ names.contains($0.key) && $0.value.count == 64 && $0.value.allSatisfy(\.isHexDigit) })
            else { throw WorldError.invalid("Invalid world atlas tile fingerprints") }
        }
        guard materialFingerprint.map({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }) ?? true else {
            throw WorldError.invalid("Invalid atlas material fingerprint")
        }
        for tile in tiles {
            guard tile.side == side else { throw WorldError.invalid("Incompatible world atlas tile scale") }
        }
    }
}

package struct WorldAtlasProgress: Codable, Sendable {
    package enum Phase: String, Codable, Sendable { case checking, resources, catalog, building, finishing, refining }
    package let phase: Phase
    package let completed: Int
    package let total: Int?
    package init(phase: Phase, completed: Int, total: Int?) {
        self.phase = phase
        self.completed = completed
        self.total = total
    }
    package func validate() throws {
        guard (0...2_004_096).contains(completed), total.map({ (0...2_004_096).contains($0) && completed <= $0 }) ?? true else {
            throw WorldError.invalid("Invalid world atlas progress counters")
        }
    }
}

package enum WorldAtlasEvent: Codable, Sendable {
    case progress(WorldAtlasProgress)
    case footprint(AtlasFootprint)
    case overview(AtlasOverview)
    case indexed(WorldAtlasIndex)
    case tile(AtlasTileKey)
    case statistics(WorldAtlasStatistics)
    case completed(WorldAtlasManifest)
    case failed(String)
    case cache(WorldAtlasCacheState)
    case removed([AtlasTileKey])
    case issue(AtlasIssue)
}

package enum WorldAtlasCacheState: String, Codable, Sendable {
    case missing, compatible, terrainChanged, appearanceChanged, upgraded

    package var message: String {
        switch self {
        case .missing: "No saved map yet · preparing the first overview"
        case .compatible: "Saved map matches · reusing cached terrain"
        case .terrainChanged: "Saved terrain changed · updating affected areas"
        case .appearanceChanged: "Map appearance changed · updating cached colors"
        case .upgraded: "Saved map needs a compatibility update"
        }
    }
}

package struct WorldAtlasDemand: Codable, Equatable, Sendable {
    package let bounds: [Double]
    package let level: Int

    package init(viewport: WorldAtlasViewport, size: SIMD2<Double>, displayScale: Double) {
        let low = viewport.world(at: .zero, size: size)
        let high = viewport.world(at: size, size: size)
        let minimum = Double(WorldLimits.horizontal.lowerBound)
        let maximum = Double(WorldLimits.horizontal.upperBound) + 1
        bounds = [max(minimum, low.x), max(minimum, low.y), min(maximum, high.x), min(maximum, high.y)]
        var level = min(16, max(0, Int(floor(log2(max(1, viewport.blocksPerPoint / displayScale))))))
        while level < 16, Self.count(bounds: bounds, level: level) > 32 { level += 1 }
        self.level = level
    }

    package func validate() throws {
        guard bounds.count == 4, bounds.allSatisfy({ $0.isFinite && abs($0) <= Double(1 << 29) }),
            bounds[0] < bounds[2], bounds[1] < bounds[3], (0...16).contains(level), Self.count(bounds: bounds, level: level) <= 32
        else { throw WorldError.invalid("Invalid atlas viewport request") }
    }

    package var keys: [AtlasTileKey] {
        let span = Double(256 << level)
        let x0 = Int(floor(bounds[0] / span))
        let x1 = Int(ceil(bounds[2] / span)) - 1
        let z0 = Int(floor(bounds[1] / span))
        let z1 = Int(ceil(bounds[3] / span)) - 1
        guard x0 <= x1, z0 <= z1 else { return [] }
        return (z0...z1).flatMap { z in (x0...x1).compactMap { try? AtlasTileKey(x: $0, z: z, level: level, side: 256) } }
            .sorted { priority($0) < priority($1) }
    }

    package func priority(_ key: AtlasTileKey) -> Double {
        let x = (Double(key.x) + 0.5) * Double(key.span)
        let z = (Double(key.z) + 0.5) * Double(key.span)
        let dx = x - (bounds[0] + bounds[2]) / 2
        let dz = z - (bounds[1] + bounds[3]) / 2
        let visible =
            x + Double(key.span) / 2 > bounds[0] && x - Double(key.span) / 2 < bounds[2]
            && z + Double(key.span) / 2 > bounds[1] && z - Double(key.span) / 2 < bounds[3]
        return (visible ? 0 : 1e20) + dx * dx + dz * dz
    }

    private static func count(bounds: [Double], level: Int) -> Double {
        let span = Double(256 << level)
        return max(0, ceil(bounds[2] / span) - floor(bounds[0] / span)) * max(0, ceil(bounds[3] / span) - floor(bounds[1] / span))
    }
}

package struct WorldAtlasStatistics: Codable, Sendable {
    package let decodedColumns: Int
    package let reusedTiles: Int
    package let sourceBytes: Int
    package let decodedSections: Int
    package let readSeconds: Double
    package let decodeSeconds: Double
    package let sectionDecodeSeconds: Double
    package let surfaceSeconds: Double
    package let writeSeconds: Double
    package let cacheReadSeconds: Double
    package let pyramidSeconds: Double
    package let buildSeconds: Double

    package init(_ result: AtlasBuildResult) {
        decodedColumns = result.tiles.reduce(0) { $0 + $1.decoded }
        reusedTiles = result.tiles.filter(\.cached).count
        sourceBytes = result.tiles.reduce(0) { $0 + $1.sourceBytes }
        decodedSections = result.tiles.reduce(0) { $0 + $1.sectionsDecoded }
        readSeconds = result.tiles.reduce(0) { $0 + $1.readSeconds }
        decodeSeconds = result.tiles.reduce(0) { $0 + $1.decodeSeconds }
        sectionDecodeSeconds = result.tiles.reduce(0) { $0 + $1.sectionDecodeSeconds }
        surfaceSeconds = result.tiles.reduce(0) { $0 + $1.surfaceSeconds }
        writeSeconds = result.tiles.reduce(0) { $0 + $1.writeSeconds }
        cacheReadSeconds = result.tiles.reduce(0) { $0 + $1.cacheReadSeconds }
        pyramidSeconds = result.pyramidSeconds
        buildSeconds = result.wallSeconds
    }

    package func validate() throws {
        guard (0...2_000_000).contains(decodedColumns), (0...2048).contains(reusedTiles), sourceBytes >= 0, decodedSections >= 0,
            [readSeconds, decodeSeconds, sectionDecodeSeconds, surfaceSeconds, writeSeconds, cacheReadSeconds, pyramidSeconds, buildSeconds]
                .allSatisfy({ $0.isFinite && $0 >= 0 })
        else { throw WorldError.invalid("Invalid world atlas preparation statistics") }
    }
}

package struct WorldAtlasIndex: Codable, Sendable {
    package let sourceKey: String
    package let level: Int
    package let side: Int
    package let bounds: [Int]
    package let columns: Int
    package let totalTiles: Int

    package init(sourceKey: String, level: Int, side: Int = 256, bounds: [Int], columns: Int, totalTiles: Int) {
        self.sourceKey = sourceKey
        self.level = level
        self.side = side
        self.bounds = bounds
        self.columns = columns
        self.totalTiles = totalTiles
    }

    package func validate() throws {
        guard sourceKey.count == 64, sourceKey.allSatisfy(\.isHexDigit), (2...16).contains(level), side == 256,
            bounds.count == 4, bounds.allSatisfy({ WorldLimits.horizontal.contains($0) }), bounds[0] <= bounds[2], bounds[1] <= bounds[3],
            (1...2_000_000).contains(columns), (1...2048).contains(totalTiles)
        else { throw WorldError.invalid("Invalid world atlas index") }
    }
}

package struct WorldAtlasViewport: Equatable, Sendable {
    package var center: SIMD2<Double> = .zero
    package var blocksPerPoint: Double = 4

    package init(center: SIMD2<Double> = .zero, blocksPerPoint: Double = 4) {
        self.center = center
        self.blocksPerPoint = blocksPerPoint
    }
    package mutating func fit(bounds: [Int], size: SIMD2<Double>) {
        guard bounds.count == 4, size.x.isFinite, size.y.isFinite, size.x > 32, size.y > 32 else { return }
        center = SIMD2(Double(bounds[0] + bounds[2]) / 2, Double(bounds[1] + bounds[3]) / 2)
        blocksPerPoint = min(65536, max(0.0625, max(Double(bounds[2] - bounds[0] + 1) / (size.x - 32), Double(bounds[3] - bounds[1] + 1) / (size.y - 32))))
    }
    package func world(at point: SIMD2<Double>, size: SIMD2<Double>) -> SIMD2<Double> { center + (point - size / 2) * blocksPerPoint }
    package mutating func pan(_ delta: SIMD2<Double>) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        center -= delta * blocksPerPoint
        let low = Double(WorldLimits.horizontal.lowerBound)
        let high = Double(WorldLimits.horizontal.upperBound)
        center = SIMD2(min(high, max(low, center.x)), min(high, max(low, center.y)))
    }
    package mutating func zoom(_ factor: Double, at point: SIMD2<Double>, size: SIMD2<Double>) {
        guard factor.isFinite, factor > 0, point.x.isFinite, point.y.isFinite, size.x.isFinite, size.y.isFinite else { return }
        let anchor = world(at: point, size: size)
        blocksPerPoint = min(65536, max(0.0625, blocksPerPoint / factor))
        center = anchor - (point - size / 2) * blocksPerPoint
        let low = Double(WorldLimits.horizontal.lowerBound)
        let high = Double(WorldLimits.horizontal.upperBound)
        center = SIMD2(min(high, max(low, center.x)), min(high, max(low, center.y)))
    }
}

package struct WorldAtlasImage: Sendable {
    package let id = UUID()
    package let key: AtlasTileKey
    package let rgba: Data
    package let known: Data
    package let heights: Data
    package var byteCount: Int { rgba.count + known.count + heights.count }

    package init(_ tile: AtlasTile) {
        key = tile.key
        rgba = tile.rgba
        known = tile.known
        heights = tile.heightBytes
    }
    package func surface(x: Int, z: Int) -> BlockPosition? {
        let localX = floorDiv(x, key.step) - key.x * key.side
        let localZ = floorDiv(z, key.step) - key.z * key.side
        guard (0..<key.side).contains(localX), (0..<key.side).contains(localZ) else { return nil }
        let index = localZ * key.side + localX
        guard known[index] != 0 else { return nil }
        let height = heights.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index * 4, as: Int32.self) }
        guard height != .min else { return nil }
        return BlockPosition(x: x, y: Int(height), z: z)
    }
}
