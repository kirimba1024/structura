import Foundation
import Voxel
import WorldModel

package struct TerrainCanopy {
    package let owners: [BlockPosition: BlockPosition]

    package init(_ source: BlockClipboard, logs: [Bool], leaves: [Bool], check: @Sendable () throws -> Void) throws {
        var trunks = Set<BlockPosition>()
        var leafCells = Set<BlockPosition>()
        let width = source.size.x
        let depth = source.size.z
        for (index, value) in source.indices.enumerated() {
            if index & 4095 == 0 { try check() }
            guard value != BlockClipboard.omitted else { continue }
            let point = BlockPosition(x: index % width, y: index / (width * depth), z: index / width % depth)
            if logs[Int(value)] { trunks.insert(point) } else if leaves[Int(value)] { leafCells.insert(point) }
        }
        let offsets = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
        var owners: [BlockPosition: BlockPosition] = [:]
        var seeds: [BlockPosition] = []
        for seed in trunks.sorted(by: { ($0.y, $0.z, $0.x) < ($1.y, $1.z, $1.x) }) where owners[seed] == nil {
            var queue = [seed]
            var head = 0
            owners[seed] = seed
            while head < queue.count {
                if head & 255 == 0 { try check() }
                let point = queue[head]
                head += 1
                seeds.append(point)
                for offset in offsets {
                    let next = point + offset
                    if trunks.contains(next), owners[next] == nil {
                        owners[next] = seed
                        queue.append(next)
                    }
                }
            }
        }
        var head = 0
        while head < seeds.count {
            if head & 255 == 0 { try check() }
            let point = seeds[head]
            head += 1
            for offset in offsets {
                let next = point + offset
                if leafCells.contains(next), owners[next] == nil {
                    owners[next] = owners[point]
                    seeds.append(next)
                }
            }
        }
        self.owners = owners
    }
}
