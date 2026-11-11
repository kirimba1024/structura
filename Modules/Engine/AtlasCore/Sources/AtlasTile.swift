import CryptoKit
import Foundation
import WorldModel

package struct AtlasTile: Codable, Sendable {
    package static let format = 2
    package let key: AtlasTileKey
    package private(set) var sourceKey: String
    package let rgba: Data
    package let known: Data
    package let heightBytes: Data
    package let linear: Data
    package let weights: Data
    package let columns: Int
    package let notGenerated: Int
    package let failed: Int
    package let knownSourceCells: UInt64
    package let issues: [AtlasIssue]
    private let checksum: Data

    package init(
        key: AtlasTileKey, sourceKey: String, rgba: Data, known: Data, heights: [Int32], linear: Data, weights: Data, columns: Int,
        notGenerated: Int = 0, failed: Int = 0, knownSourceCells: UInt64, issues: [AtlasIssue] = []
    ) {
        self.key = key
        self.sourceKey = sourceKey
        self.rgba = rgba
        self.known = known
        heightBytes = heights.withUnsafeBytes { Data($0) }
        self.linear = linear
        self.weights = weights
        self.columns = columns
        self.notGenerated = notGenerated
        self.failed = failed
        self.knownSourceCells = knownSourceCells
        self.issues = issues
        checksum = Self.digest(rgba, known, heightBytes, linear, weights)
    }

    package func reusing(sourceKey: String) -> Self {
        var result = self
        result.sourceKey = sourceKey
        return result
    }

    package func validate(key: AtlasTileKey, sourceKey: String) throws {
        let count = key.side * key.side
        guard self.key == key, self.sourceKey == sourceKey, rgba.count == count * 4, known.count == count, heightBytes.count == count * 4,
            linear.count == count * 16, weights.count == count * 8,
            (0...2_000_000).contains(columns), (0...columns).contains(notGenerated), (0...columns).contains(failed), notGenerated + failed <= columns,
            knownSourceCells <= UInt64(columns) * 256, checksum == Self.digest(rgba, known, heightBytes, linear, weights)
        else {
            throw WorldError.invalid("Invalid or incompatible atlas cache tile")
        }
        let sum = try weights.withUnsafeBytes { bytes -> UInt64 in
            var sum: UInt64 = 0
            for i in 0..<count {
                let weight = bytes.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)
                guard weight <= UInt64(key.step * key.step) else { throw WorldError.invalid("Invalid atlas coverage weight") }
                sum += weight
            }
            return sum
        }
        guard sum == knownSourceCells else { throw WorldError.invalid("Atlas coverage accounting does not match its payload") }
    }

    package func height(at index: Int) -> Int32 {
        precondition((0..<key.side * key.side).contains(index))
        return heightBytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index * 4, as: Int32.self) }
    }

    private static func digest(_ rgba: Data, _ known: Data, _ heights: Data, _ linear: Data, _ weights: Data) -> Data {
        var hash = SHA256()
        hash.update(data: rgba)
        hash.update(data: known)
        hash.update(data: linear)
        hash.update(data: weights)
        hash.update(data: heights)
        return Data(hash.finalize())
    }
}

package struct AtlasTileAccumulator {
    package static func workingBytes(side: Int) -> Int {
        side * side * (MemoryLayout<SIMD4<Double>>.stride + MemoryLayout<Double>.stride + 2 * MemoryLayout<UInt64>.stride)
    }
    package let key: AtlasTileKey
    private var colors: [SIMD4<Double>]
    private var counts: [UInt64]
    private var heights: [Double]
    private var heightCounts: [UInt64]
    package private(set) var knownCells: UInt64 = 0

    package init(key: AtlasTileKey) {
        self.key = key
        let count = key.side * key.side
        colors = .init(repeating: .zero, count: count)
        counts = .init(repeating: 0, count: count)
        heights = .init(repeating: 0, count: count)
        heightCounts = .init(repeating: 0, count: count)
    }

    package mutating func add(_ surface: AtlasSurface, at address: ColumnAddress) throws {
        guard surface.colors.count == 256, surface.known.count == 256, surface.heights.count == 256 else {
            throw WorldError.invalid("Invalid atlas surface dimensions")
        }
        let dx = address.x * 16 - key.x * key.span
        let dz = address.z * 16 - key.z * key.span
        guard dx >= 0, dz >= 0, dx + 16 <= key.span, dz + 16 <= key.span else { throw WorldError.invalid("Column is outside its atlas tile") }
        for z in 0..<16 {
            for x in 0..<16 {
                let cell = x + z * 16
                guard surface.known[cell] != 0 else { continue }
                let target = (dx + x) / key.step + (dz + z) / key.step * key.side
                colors[target] += SIMD4<Double>(surface.colors[cell])
                counts[target] += 1
                knownCells += 1
                if surface.heights[cell] != .min {
                    heights[target] += Double(surface.heights[cell])
                    heightCounts[target] += 1
                }
            }
        }
    }

    package mutating func add(_ child: AtlasTile) throws {
        guard child.key.side == key.side, child.key.level + 1 == key.level,
            floorDiv(child.key.x, 2) == key.x, floorDiv(child.key.z, 2) == key.z
        else {
            throw WorldError.invalid("Incompatible atlas pyramid child")
        }
        let side = key.side
        let dx = (child.key.x - key.x * 2) * side
        let dz = (child.key.z - key.z * 2) * side
        try child.linear.withUnsafeBytes { values in
            try child.weights.withUnsafeBytes { weights in
                for z in 0..<side {
                    for x in 0..<side {
                        let i = x + z * side
                        let weight = weights.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)
                        guard weight > 0 else { continue }
                        let color = values.loadUnaligned(fromByteOffset: i * 16, as: SIMD4<Float>.self)
                        guard (0..<4).allSatisfy({ color[$0].isFinite && color[$0] >= 0 && color[$0] <= 1 }),
                            weight <= UInt64(child.key.step * child.key.step)
                        else { throw WorldError.invalid("Invalid atlas pyramid accumulator") }
                        let target = (dx + x) / 2 + (dz + z) / 2 * side
                        colors[target] += SIMD4<Double>(color) * Double(weight)
                        counts[target] += weight
                        knownCells += weight
                        let height = child.height(at: i)
                        if height != .min {
                            heights[target] += Double(height) * Double(weight)
                            heightCounts[target] += weight
                        }
                    }
                }
            }
        }
    }

    package func finish(sourceKey: String, columns: Int, notGenerated: Int = 0, failed: Int = 0, issues: [AtlasIssue] = []) -> AtlasTile {
        let count = key.side * key.side
        let area = UInt64(key.step * key.step)
        var rgba = Data(count: count * 4)
        var known = Data(count: count)
        var outputHeights = [Int32](repeating: .min, count: count)
        var linear = [SIMD4<Float>](repeating: .zero, count: count)
        for i in 0..<count where counts[i] > 0 {
            linear[i] = SIMD4<Float>(colors[i] / Double(counts[i]))
            for c in 0..<4 { linear[i][c] = max(0, min(1, linear[i][c])) }
            let value = AtlasColor.rgba(linear[i])
            for c in 0..<4 { rgba[i * 4 + c] = value[c] }
            known[i] = max(1, UInt8(clamping: Int((counts[i] * 255 + area / 2) / area)))
            if heightCounts[i] > 0 { outputHeights[i] = Int32((heights[i] / Double(heightCounts[i])).rounded()) }
        }
        return AtlasTile(
            key: key, sourceKey: sourceKey, rgba: rgba, known: known, heights: outputHeights,
            linear: linear.withUnsafeBytes { Data($0) }, weights: counts.withUnsafeBytes { Data($0) }, columns: columns,
            notGenerated: notGenerated, failed: failed, knownSourceCells: knownCells, issues: issues)
    }
}

package struct AtlasTileStore: Sendable {
    package let directory: URL
    package let sourceKey: String
    private let willWrite: (@Sendable (Int, URL) throws -> Void)?

    package init(directory: URL, sourceKey: String, world: URL, willWrite: (@Sendable (Int, URL) throws -> Void)? = nil) throws {
        try AtlasPaths.requireOutside(directory, world: world)
        guard !sourceKey.isEmpty, sourceKey.utf8.count <= 128,
            sourceKey.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 })
        else {
            throw WorldError.invalid("Invalid atlas cache namespace")
        }
        self.sourceKey = sourceKey
        self.willWrite = willWrite
        self.directory = directory.appendingPathComponent(sourceKey)
        try AtlasPaths.requireOutside(self.directory, world: world)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    package func file(_ key: AtlasTileKey) -> URL { directory.appendingPathComponent(key.name + ".atlas") }

    package func read(_ key: AtlasTileKey) throws -> AtlasTile? {
        try autoreleasepool {
            let file = file(key)
            try Self.requireRegularCacheFile(file)
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let limit = 4 << 20
            let bytes = try handle.read(upToCount: limit + 1) ?? Data()
            guard bytes.count <= limit else { throw WorldError.invalid("Atlas cache tile exceeds its read limit") }
            let tile = try PropertyListDecoder().decode(AtlasTile.self, from: bytes)
            try tile.validate(key: key, sourceKey: sourceKey)
            return tile
        }
    }

    package func write(_ tile: AtlasTile) throws {
        try autoreleasepool {
            try tile.validate(key: tile.key, sourceKey: sourceKey)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let file = file(tile.key)
            try Self.requireRegularCacheFile(file)
            let data = try encoder.encode(tile)
            guard data.count <= 4 << 20 else { throw WorldError.invalid("Atlas cache tile exceeds its write limit") }
            try willWrite?(data.count, file)
            try data.write(to: file, options: .atomic)
        }
    }
    private static func requireRegularCacheFile(_ file: URL) throws {
        if let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
            attributes[.type] as? FileAttributeType != .typeRegular
        {
            throw WorldError.invalid("Atlas cache tiles must be regular files")
        }
    }
}
