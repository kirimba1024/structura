import CryptoKit
import Foundation
import WorldFiles
import WorldModel

package struct AtlasIssue: Codable, Sendable {
    package let phase: String
    package let location: String
    package let reason: String

    package init(_ error: any Error, phase: String, location: String) {
        self.phase = phase
        self.location = location
        reason = error.localizedDescription
    }
}

package struct AtlasTileKey: Codable, Hashable, Sendable, Comparable {
    package let x: Int
    package let z: Int
    package let level: Int
    package let side: Int
    package var step: Int { 1 << level }
    package var span: Int { side * step }
    package var name: String { "\(side)-\(level)-\(x)-\(z)" }

    package func parent() throws -> AtlasTileKey {
        try AtlasTileKey(x: floorDiv(x, 2), z: floorDiv(z, 2), level: level + 1, side: side)
    }

    package init(x: Int, z: Int, level: Int, side: Int) throws {
        guard (0...16).contains(level), [128, 256].contains(side), (-4_000_000..<4_000_000).contains(x), (-4_000_000..<4_000_000).contains(z) else {
            throw WorldError.invalid("Invalid atlas tile coordinates or scale")
        }
        self.x = x
        self.z = z
        self.level = level
        self.side = side
    }

    private enum CodingKeys: String, CodingKey { case x, z, level, side }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            x: values.decode(Int.self, forKey: .x), z: values.decode(Int.self, forKey: .z),
            level: values.decode(Int.self, forKey: .level), side: values.decode(Int.self, forKey: .side))
    }

    package static func < (a: Self, b: Self) -> Bool {
        (a.level, a.side, a.z, a.x) < (b.level, b.side, b.z, b.x)
    }
}

package struct AtlasJob: Sendable {
    package let key: AtlasTileKey
    package let columns: [ColumnAddress]

    package init(key: AtlasTileKey, columns: [ColumnAddress]) {
        self.key = key
        self.columns = columns
    }
}

package struct AtlasCatalog: Sendable {
    package let jobs: [AtlasJob]
    package let issues: [AtlasIssue]
    package let regions: Int
    package let emptyRegions: Int
    package let columns: Int
    package let bounds: [Int]
    package let fingerprint: String

    package func pyramidLevels(above key: AtlasTileKey) -> Range<Int> {
        let span = max(bounds[2] - bounds[0] + 1, bounds[3] - bounds[1] + 1)
        let maximum = min(16, max(key.level, Int(ceil(log2(Double(span) / Double(key.side))))))
        return (key.level + 1)..<(maximum + 1)
    }

    package init(jobs: [AtlasJob], issues: [AtlasIssue], regions: Int, emptyRegions: Int, columns: Int, bounds: [Int], fingerprint: String) {
        self.jobs = jobs
        self.issues = issues
        self.regions = regions
        self.emptyRegions = emptyRegions
        self.columns = columns
        self.bounds = bounds
        self.fingerprint = fingerprint
    }

    package static func read(world: URL, level: Int, side: Int, check: () throws -> Void = {}) throws -> Self {
        _ = try AtlasTileKey(x: 0, z: 0, level: level, side: side)
        let regions = try AnvilReader(world: world).regionFiles(check: check)
        guard regions.count <= 4096 else { throw WorldError.invalid("Prototype catalog exceeds its 4096-region limit") }
        var jobs: [AtlasTileKey: [ColumnAddress]] = [:]
        var issues: [AtlasIssue] = []
        var count = 0
        var empty = 0
        var lowX = Int.max
        var lowZ = Int.max
        var highX = Int.min
        var highZ = Int.min
        var hash = SHA256()
        for region in regions {
            try check()
            do {
                let attributes = try region.file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let addresses = try region.columns(check: check)
                hash.update(
                    data: Data(
                        "\(region.file.lastPathComponent):\(attributes.fileSize ?? 0):\(attributes.contentModificationDate?.timeIntervalSince1970 ?? 0)".utf8))
                if addresses.isEmpty { empty += 1 }
                for address in addresses {
                    let key = try AtlasTileKey(x: floorDiv(address.x * 16, side << level), z: floorDiv(address.z * 16, side << level), level: level, side: side)
                    jobs[key, default: []].append(address)
                    count += 1
                    guard count <= 2_000_000 else { throw WorldError.invalid("Prototype catalog exceeds its two-million-column limit") }
                    lowX = min(lowX, address.x * 16)
                    lowZ = min(lowZ, address.z * 16)
                    highX = max(highX, address.x * 16 + 15)
                    highZ = max(highZ, address.z * 16 + 15)
                    hash.update(data: Data("\(address.x),\(address.z);".utf8))
                }
            } catch is CancellationError { throw CancellationError() } catch {
                issues.append(AtlasIssue(error, phase: "catalog", location: region.file.lastPathComponent))
            }
        }
        guard count <= 2_000_000 else { throw WorldError.invalid("Prototype catalog exceeds its two-million-column limit") }
        guard count > 0 else { throw WorldError.invalid("No terrain chunk entries were found") }
        return Self(
            jobs: jobs.keys.sorted().map { AtlasJob(key: $0, columns: jobs[$0]!) }, issues: issues, regions: regions.count,
            emptyRegions: empty, columns: count, bounds: [lowX, lowZ, highX, highZ], fingerprint: hash.finalize().map { String(format: "%02x", $0) }.joined())
    }

    package func selecting(_ key: AtlasTileKey) throws -> Self? {
        guard let first = jobs.first, key.level < first.key.level, key.side == first.key.side else {
            throw WorldError.invalid("Invalid atlas refinement scale")
        }
        let span = first.key.span
        let parent = try AtlasTileKey(x: floorDiv(key.x * key.span, span), z: floorDiv(key.z * key.span, span), level: first.key.level, side: first.key.side)
        let columns =
            jobs.first { $0.key == parent }?.columns.filter {
                let x = $0.x * 16
                let z = $0.z * 16
                return x >= key.x * key.span && x < (key.x + 1) * key.span && z >= key.z * key.span && z < (key.z + 1) * key.span
            } ?? []
        guard !columns.isEmpty else { return nil }
        return Self(
            jobs: [AtlasJob(key: key, columns: columns)], issues: [], regions: regions, emptyRegions: 0, columns: columns.count,
            bounds: [
                max(bounds[0], key.x * key.span), max(bounds[1], key.z * key.span), min(bounds[2], (key.x + 1) * key.span - 1),
                min(bounds[3], (key.z + 1) * key.span - 1),
            ], fingerprint: fingerprint)
    }

    package func coarsened(to level: Int, check: () throws -> Void = {}) throws -> Self {
        guard let first = jobs.first, level >= first.key.level else { throw WorldError.invalid("Invalid atlas catalog scale") }
        _ = try AtlasTileKey(x: 0, z: 0, level: level, side: first.key.side)
        var grouped: [AtlasTileKey: [ColumnAddress]] = [:]
        var visited = 0
        for job in jobs {
            for address in job.columns {
                if visited & 1023 == 0 { try check() }
                let key = try AtlasTileKey(
                    x: floorDiv(address.x * 16, first.key.side << level), z: floorDiv(address.z * 16, first.key.side << level),
                    level: level, side: first.key.side)
                grouped[key, default: []].append(address)
                visited += 1
            }
        }
        return Self(
            jobs: grouped.keys.sorted().map { AtlasJob(key: $0, columns: grouped[$0]!) }, issues: issues, regions: regions,
            emptyRegions: emptyRegions, columns: columns, bounds: bounds, fingerprint: fingerprint)
    }
}

package enum AtlasPaths {
    package static func requireOutside(_ output: URL, world: URL) throws {
        let source = canonical(world).path.lowercased()
        let target = canonical(output).path.lowercased()
        guard target != "/", target != source, !target.hasPrefix(source + "/"), !source.hasPrefix(target + "/") else {
            throw WorldError.invalid("Atlas output and cache must be outside the source world")
        }
    }

    private static func canonical(_ url: URL) -> URL {
        var parent = url.standardizedFileURL
        var suffix: [String] = []
        while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" {
            suffix.append(parent.lastPathComponent)
            parent.deleteLastPathComponent()
        }
        return suffix.reversed().reduce(parent.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.standardizedFileURL
    }
}
