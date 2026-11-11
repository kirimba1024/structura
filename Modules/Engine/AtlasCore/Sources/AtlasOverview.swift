import Foundation
import Minecraft
import WorldModel

package struct AtlasOverview: Codable, Equatable, Sendable {
    package let sourceKey: String
    package let origin: [Int]
    package let step: Int
    package let width: Int
    package let height: Int
    package let rgba: Data
    package let knownSourceCells: UInt64

    package func validate() throws {
        guard sourceKey.utf8.count == 64, sourceKey.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
            step > 0, step <= 1 << 22, step.nonzeroBitCount == 1, (1...128).contains(width), (1...128).contains(height),
            origin.count == 2,
            origin.allSatisfy({ (floorDiv(WorldLimits.horizontal.lowerBound, step) * step...WorldLimits.horizontal.upperBound).contains($0) }),
            rgba.count == width * height * 4, knownSourceCells <= 2_000_000 * 256
        else { throw WorldError.invalid("Invalid partial atlas overview") }
    }
}

package final class AtlasOverviewBuilder: @unchecked Sendable {
    private struct Sample {
        var color = SIMD4<Double>.zero
        var weight: UInt64 = 0
    }
    private let sourceKey: String
    private let origin: SIMD2<Int>
    private let step: Int
    private let width: Int
    private let height: Int
    private let total: UInt64
    private let lock = NSLock()
    private var contributions: [AtlasTileKey: [Int: Sample]] = [:]
    private var samples: [Sample]

    package init(bounds: [Int], columns: Int, sourceKey: String) throws {
        guard bounds.count == 4, bounds.allSatisfy({ WorldLimits.horizontal.contains($0) }), bounds[0] <= bounds[2], bounds[1] <= bounds[3],
            (1...2_000_000).contains(columns)
        else { throw WorldError.invalid("Invalid atlas overview bounds") }
        self.sourceKey = sourceKey
        var step = 16
        while floorDiv(bounds[2], step) - floorDiv(bounds[0], step) + 1 > 128 || floorDiv(bounds[3], step) - floorDiv(bounds[1], step) + 1 > 128 { step *= 2 }
        self.step = step
        origin = .init(floorDiv(bounds[0], step) * step, floorDiv(bounds[1], step) * step)
        width = (bounds[2] - origin.x) / step + 1
        height = (bounds[3] - origin.y) / step + 1
        total = UInt64(columns) * 256
        samples = .init(repeating: Sample(), count: width * height)
    }

    package func replace(_ tile: AtlasTile) throws -> AtlasOverview {
        try tile.validate(key: tile.key, sourceKey: sourceKey)
        return try lock.withLock {
            var next: [Int: Sample] = [:]
            try tile.weights.withUnsafeBytes { weights in
                try tile.linear.withUnsafeBytes { colors in
                    for z in 0..<tile.key.side {
                        try Task.checkCancellation()
                        for x in 0..<tile.key.side {
                            let index = x + z * tile.key.side
                            let weight = weights.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                            guard weight > 0 else { continue }
                            let px = floorDiv(tile.key.x * tile.key.span + x * tile.key.step - origin.x, step)
                            let pz = floorDiv(tile.key.z * tile.key.span + z * tile.key.step - origin.y, step)
                            guard (0..<width).contains(px), (0..<height).contains(pz) else { continue }
                            let target = px + pz * width
                            let color = colors.loadUnaligned(fromByteOffset: index * 16, as: SIMD4<Float>.self)
                            guard (0..<4).allSatisfy({ color[$0].isFinite && color[$0] >= 0 && color[$0] <= 1 }) else {
                                throw WorldError.invalid("Invalid partial atlas color sample")
                            }
                            next[target, default: Sample()].color += SIMD4<Double>(color) * Double(weight)
                            next[target, default: Sample()].weight += weight
                        }
                    }
                }
            }
            for (index, value) in contributions[tile.key] ?? [:] {
                samples[index].color -= value.color
                samples[index].weight -= value.weight
            }
            for (index, value) in next {
                samples[index].color += value.color
                samples[index].weight += value.weight
            }
            contributions[tile.key] = next
            let known = samples.reduce(UInt64(0)) { $0 + $1.weight }
            let factor = known * 16 < total ? 8 : known * 4 < total ? 4 : known * 2 < total ? 2 : 1
            let w = (width + factor - 1) / factor
            let h = (height + factor - 1) / factor
            var coarse = [Sample](repeating: Sample(), count: w * h)
            for z in 0..<height {
                for x in 0..<width {
                    let source = samples[x + z * width]
                    let target = x / factor + z / factor * w
                    coarse[target].color += source.color
                    coarse[target].weight += source.weight
                }
            }
            var pixels = Data(count: w * h * 4)
            for (index, value) in coarse.enumerated() where value.weight > 0 {
                let color = AtlasColor.rgba(SIMD4<Float>(value.color / Double(value.weight)))
                for channel in 0..<4 { pixels[index * 4 + channel] = color[channel] }
            }
            let result = AtlasOverview(
                sourceKey: sourceKey, origin: [origin.x, origin.y], step: step * factor, width: w, height: h, rgba: pixels, knownSourceCells: known)
            try result.validate()
            return result
        }
    }
}
