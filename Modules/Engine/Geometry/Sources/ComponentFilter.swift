import WorldModel
import Foundation

package enum ComponentFilter {
    package static func components(_ value: BlockClipboard,connectivity: Int = 26,check: @Sendable () throws -> Void = {}) throws -> [[Int]] {
        try check()
        guard connectivity == 6 || connectivity == 26 else { throw WorldError.invalid("Connectivity must be 6 or 26") }
        try value.validate()
        let grid = try VoxelGrid(value,check: check)
        var seen = [Bool](repeating: false,count: grid.solid.count),result: [[Int]] = []
        for start in seen.indices {
            if start & 4095 == 0 { try check() }
            guard grid.solid[start] && !seen[start] else { continue }
            var queue = [start],cursor = 0; seen[start] = true
            while cursor < queue.count {
                let i = queue[cursor]; cursor += 1
                if cursor & 4095 == 0 { try check() }
                let p = PlacementAnalysis.position(i,size: value.size)
                for dy in -1...1 { for dz in -1...1 { for dx in -1...1 {
                    let distance = abs(dx)+abs(dy)+abs(dz)
                    guard distance > 0,connectivity == 26 || distance == 1,
                          let n = BlockVolumeIndex.index(BlockPosition(x: p.x+dx,y: p.y+dy,z: p.z+dz),size: value.size),grid.solid[n],!seen[n] else { continue }
                    seen[n] = true; queue.append(n)
                } } }
            }
            result.append(queue)
        }
        return result.sorted { $0.count == $1.count ? $0[0] < $1[0] : $0.count > $1.count }
    }

    package static func keeping(_ value: BlockClipboard,minimum: Int = 1,maximumParts: Int = Int.max,connectivity: Int = 26,check: @Sendable () throws -> Void = {}) throws -> BlockClipboard {
        guard minimum > 0,maximumParts > 0 else { throw WorldError.invalid("Component limits must be positive") }
        let groups = try components(value,connectivity: connectivity,check: check)
        let keep = Set(groups.filter { $0.count >= minimum }.prefix(maximumParts).flatMap { $0 })
        return try PlacementAnalysis.replacing(value,states: try value.indices.indices.map { i in
            if i & 4095 == 0 { try check() }
            let state = value.indices[i] == .max ? nil : value.palette[Int(value.indices[i])]
            return state?.isAir == false && !keep.contains(i) ? BlockState.air : nil
        },check: check)
    }
}

package struct PaletteColourReport: Codable,Sendable {
    package let coveredBlocks: Int
    package let luminanceMean: Double
    package let luminanceP10: Double
    package let luminanceP90: Double
    package let warmShare: Double

    package static func measure(_ value: BlockClipboard,colors: [String: SIMD3<Double>]) -> Self? {
        var counts: [String: Int] = [:]
        for id in value.indices where id != .max {
            let state = value.palette[Int(id)]
            if !state.isAir { counts[state.identifier,default: 0] += 1 }
        }
        var samples: [(Double,Int)] = [],sum = 0.0,total = 0,warm = 0
        for state in counts.keys.sorted() {
            let count = counts[state]!
            guard let c = colors[state],c.x.isFinite,c.y.isFinite,c.z.isFinite else { continue }
            let l = c.x*0.299+c.y*0.587+c.z*0.114
            samples.append((l,count)); total += count; sum += l*Double(count)
            if c.x > c.z { warm += count }
        }
        guard total > 0 else { return nil }
        samples.sort { $0.0 < $1.0 }
        func percentile(_ q: Double) -> Double {
            var count = 0
            for (value,weight) in samples { count += weight; if Double(count) >= Double(total)*q { return value } }
            return samples.last!.0
        }
        return Self(coveredBlocks: total,luminanceMean: sum/Double(total),luminanceP10: percentile(0.1),luminanceP90: percentile(0.9),warmShare: Double(warm)/Double(total))
    }
    package init(coveredBlocks: Int, luminanceMean: Double, luminanceP10: Double, luminanceP90: Double, warmShare: Double) {
        self.coveredBlocks = coveredBlocks
        self.luminanceMean = luminanceMean
        self.luminanceP10 = luminanceP10
        self.luminanceP90 = luminanceP90
        self.warmShare = warmShare
    }
}
