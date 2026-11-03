import AtlasCore
import Foundation

package struct WorldAtlasTilePlan: Sendable {
    package let level: Int
    package let keys: [AtlasTileKey]
    package let fallback: [AtlasTileKey]

    package init(available: [Int: Set<AtlasTileKey>], viewport: WorldAtlasViewport, size: SIMD2<Double>, displayScale: Double, previousLevel: Int?) {
        let pixels = max(1, min(65536, viewport.blocksPerPoint / displayScale))
        var desired = Int(floor(log2(pixels)))
        if let previousLevel, pixels >= pow(2, Double(previousLevel)), pixels < pow(2, Double(previousLevel + 1)) * 1.15 {
            desired = previousLevel
        }
        let low = viewport.world(at: .zero, size: size)
        let high = viewport.world(at: size, size: size)
        let groups = available
        var visibleCache: [Int: [AtlasTileKey]] = [:]
        func visible(_ level: Int) -> [AtlasTileKey] {
            if let cached = visibleCache[level] { return cached }
            guard let tiles = groups[level], let first = tiles.first else { return [] }
            let span = Double(first.span)
            let x0 = Int(floor(low.x / span))
            let x1 = Int(ceil(high.x / span)) - 1
            let z0 = Int(floor(low.y / span))
            let z1 = Int(ceil(high.y / span)) - 1
            guard x0 <= x1, z0 <= z1 else { return [] }
            let candidates: [AtlasTileKey]
            if Double(x1 - x0 + 1) * Double(z1 - z0 + 1) < Double(tiles.count) {
                var result: [AtlasTileKey] = []
                for z in z0...z1 {
                    for x in x0...x1 {
                        if let key = try? AtlasTileKey(x: x, z: z, level: level, side: first.side), tiles.contains(key) { result.append(key) }
                    }
                }
                candidates = result
            } else {
                candidates = tiles.filter { (x0...x1).contains($0.x) && (z0...z1).contains($0.z) }
            }
            func distance(_ key: AtlasTileKey) -> Double {
                let x = (Double(key.x) + 0.5) * span - viewport.center.x
                let z = (Double(key.z) + 0.5) * span - viewport.center.y
                return x * x + z * z
            }
            let result = candidates.sorted { a, b in
                let first = distance(a)
                let second = distance(b)
                return first == second ? a < b : first < second
            }
            visibleCache[level] = result
            return result
        }
        let levels = groups.keys.sorted { (abs($0 - desired), $0) < (abs($1 - desired), $1) }
        let preferred = levels.first(where: { !visible($0).isEmpty }) ?? desired
        let selected = levels.first { $0 >= preferred && !visible($0).isEmpty && visible($0).count <= 64 } ?? preferred
        level = selected
        keys = Array(visible(selected).prefix(64))
        let coarse = groups.keys.filter { $0 > selected }.sorted().first { !visible($0).isEmpty && visible($0).count <= 64 }
        fallback = coarse.map { Array(visible($0).prefix(64)) } ?? []
    }
}
