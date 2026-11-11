import Foundation

package enum VoxelComponents {
    package struct Labeling: Sendable {
        package let labels: [Int32]
        package let sizes: [Int]
        package let enclosedSizes: [Int]
    }

    package static func label(
        _ mask: [Bool], size: SIMD3<Int>, connectivity: Int, known: [Bool]? = nil,
        check: @Sendable () throws -> Void = {}
    ) rethrows -> Labeling {
        var labels = [Int32](repeating: 0, count: mask.count)
        var sizes: [Int] = []
        var enclosedSizes: [Int] = []
        var queue: [Int] = []
        var neighborOffsets: [SIMD3<Int>] = []
        for dy in -1...1 {
            for dz in -1...1 {
                for dx in -1...1 {
                    let distance = abs(dx) + abs(dy) + abs(dz)
                    if distance > 0 && (connectivity == 26 || distance == 1) { neighborOffsets.append(SIMD3(dx, dy, dz)) }
                }
            }
        }
        let layerSize = size.x * size.z
        for start in mask.indices {
            if start & 4095 == 0 { try check() }
            guard mask[start] && labels[start] == 0 else { continue }
            let label = Int32(sizes.count + 1)
            labels[start] = label
            queue = [start]
            var cursor = 0
            var isOpen = false
            while cursor < queue.count {
                if cursor & 4095 == 0 { try check() }
                let index = queue[cursor]
                cursor += 1
                let x = index % size.x
                let z = index / size.x % size.z
                let y = index / layerSize
                for offset in neighborOffsets {
                    let neighborX = x + offset.x
                    let neighborY = y + offset.y
                    let neighborZ = z + offset.z
                    guard neighborX >= 0, neighborY >= 0, neighborZ >= 0, neighborX < size.x, neighborY < size.y, neighborZ < size.z else {
                        isOpen = true
                        continue
                    }
                    let neighborIndex = neighborX + neighborZ * size.x + neighborY * layerSize
                    if known?[neighborIndex] == false { isOpen = true }
                    if mask[neighborIndex] && labels[neighborIndex] == 0 {
                        labels[neighborIndex] = label
                        queue.append(neighborIndex)
                    }
                }
            }
            sizes.append(queue.count)
            if !isOpen { enclosedSizes.append(queue.count) }
        }
        return Labeling(labels: labels, sizes: sizes, enclosedSizes: enclosedSizes)
    }
}
