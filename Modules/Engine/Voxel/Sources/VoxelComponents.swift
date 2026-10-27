import Foundation

package enum VoxelComponents {
    package struct Labeling: Sendable {
        package let labels: [Int32]
        package let sizes: [Int]
        package let enclosedSizes: [Int]
    }

    package static func label(_ mask: [Bool],size: SIMD3<Int>,connectivity: Int,known: [Bool]? = nil,
                      check: @Sendable () throws -> Void = {}) rethrows -> Labeling {
        var labels = [Int32](repeating: 0,count: mask.count),sizes: [Int] = [],enclosed: [Int] = [],queue: [Int] = []
        var offsets: [SIMD3<Int>] = []
        for dy in -1...1 { for dz in -1...1 { for dx in -1...1 {
            let distance = abs(dx)+abs(dy)+abs(dz)
            if distance > 0 && (connectivity == 26 || distance == 1) { offsets.append(SIMD3(dx,dy,dz)) }
        } } }
        let plane = size.x*size.z
        for start in mask.indices {
            if start & 4095 == 0 { try check() }
            guard mask[start] && labels[start] == 0 else { continue }
            let label = Int32(sizes.count+1)
            labels[start] = label; queue = [start]
            var cursor = 0,open = false
            while cursor < queue.count {
                if cursor & 4095 == 0 { try check() }
                let i = queue[cursor]; cursor += 1
                let x = i%size.x,z = i/size.x%size.z,y = i/plane
                for offset in offsets {
                    let nx = x+offset.x,ny = y+offset.y,nz = z+offset.z
                    guard nx >= 0,ny >= 0,nz >= 0,nx < size.x,ny < size.y,nz < size.z else { open = true; continue }
                    let n = nx+nz*size.x+ny*plane
                    if known?[n] == false { open = true }
                    if mask[n] && labels[n] == 0 { labels[n] = label; queue.append(n) }
                }
            }
            sizes.append(queue.count)
            if !open { enclosed.append(queue.count) }
        }
        return Labeling(labels: labels,sizes: sizes,enclosedSizes: enclosed)
    }
}
