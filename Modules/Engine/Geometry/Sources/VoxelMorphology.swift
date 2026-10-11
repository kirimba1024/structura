import Foundation

package enum VoxelMorphology {
    package static let unreachable = Int64.max

    package static func squaredDistances(to features: [Bool],size: SIMD3<Int>,check: @Sendable () throws -> Void = {}) rethrows -> [Int64] {
        try check()
        var distances = features.map { $0 ? 0 : unreachable },untracked: [Int32] = []
        for axis in [0,2,1] where size[axis] > 1 { try transform(&distances,nearest: &untracked,size: size,axis: axis,check: check) }
        return distances
    }

    package static func nearestFeatures(_ features: [Bool],size: SIMD3<Int>,check: @Sendable () throws -> Void = {}) rethrows -> [Int32] {
        try check()
        var distances = features.map { $0 ? 0 : unreachable },nearest = features.indices.map { features[$0] ? Int32($0) : -1 }
        for axis in [0,2,1] where size[axis] > 1 { try transform(&distances,nearest: &nearest,size: size,axis: axis,check: check) }
        return nearest
    }

    package static func dilated(_ mask: [Bool],size: SIMD3<Int>,radius: Double,check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try check()
        guard radius > 0,mask.contains(true) else { return mask }
        return try squaredDistances(to: mask,size: size,check: check).map { Double($0) <= radius*radius }
    }

    package static func eroded(_ mask: [Bool],size: SIMD3<Int>,radius: Double,check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try check()
        guard radius > 0 else { return mask }
        return try squaredDistances(to: mask.map { !$0 },size: size,check: check).map { Double($0) > radius*radius }
    }

    package static func closed(_ mask: [Bool],size: SIMD3<Int>,radius: Double,check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try eroded(dilated(mask,size: size,radius: radius,check: check),size: size,radius: radius,check: check)
    }

    package static func filledHoles(_ mask: [Bool],size: SIMD3<Int>,axes: [Int] = [0,1,2],check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        let strides = SIMD3(1,size.x*size.z,size.x)
        var outside = [Bool](repeating: false,count: mask.count),queue: [Int] = []
        for i in mask.indices {
            if i & 4095 == 0 { try check() }
            guard !mask[i] else { continue }
            let p = SIMD3(i%size.x,i/(size.x*size.z),i/size.x%size.z)
            if axes.contains(where: { p[$0] == 0 || p[$0] == size[$0]-1 }) { outside[i] = true; queue.append(i) }
        }
        var cursor = 0
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let i = queue[cursor]; cursor += 1
            let p = SIMD3(i%size.x,i/(size.x*size.z),i/size.x%size.z)
            for axis in axes {
                for step in [-1,1] where (0..<size[axis]).contains(p[axis]+step) {
                    let n = i+step*strides[axis]
                    if !mask[n] && !outside[n] { outside[n] = true; queue.append(n) }
                }
            }
        }
        return mask.indices.map { mask[$0] || !outside[$0] }
    }

    private static func transform(_ distances: inout [Int64],nearest: inout [Int32],size: SIMD3<Int>,axis: Int,check: @Sendable () throws -> Void) rethrows {
        let count = size[axis],stride = [1,size.x*size.z,size.x][axis],plane = size.x*size.z,tracking = !nearest.isEmpty
        var line = [Int64](repeating: 0,count: count),features = [Int32](repeating: 0,count: count)
        var sites = [Int](repeating: 0,count: count),bounds = [Double](repeating: 0,count: count+1)
        var lines = 0
        try distances.withUnsafeMutableBufferPointer { distances in try nearest.withUnsafeMutableBufferPointer { nearest in
            for y in 0..<(axis == 1 ? 1 : size.y) { for z in 0..<(axis == 2 ? 1 : size.z) { for x in 0..<(axis == 0 ? 1 : size.x) {
                if lines & 255 == 0 { try check() }
                lines += 1
                let start = x+z*size.x+y*plane
                var k = -1
                for q in 0..<count {
                    if q > 0 && q & 4095 == 0 { try check() }
                    let value = distances[start+q*stride]
                    line[q] = value
                    if tracking { features[q] = nearest[start+q*stride] }
                    guard value != unreachable else { continue }
                    var bound = -Double.infinity
                    while k >= 0 {
                        let p = sites[k]
                        bound = Double(line[q]+Int64(q*q)-line[p]-Int64(p*p))/Double(2*(q-p))
                        if bound > bounds[k] { break }
                        k -= 1
                    }
                    k += 1; sites[k] = q; bounds[k] = k == 0 ? -.infinity : bound; bounds[k+1] = .infinity
                }
                guard k >= 0 else { continue }
                k = 0
                for q in 0..<count {
                    if q > 0 && q & 4095 == 0 { try check() }
                    while bounds[k+1] < Double(q) { k += 1 }
                    let site = sites[k],offset = Int64(q-site)
                    distances[start+q*stride] = offset*offset+line[site]
                    if tracking { nearest[start+q*stride] = features[site] }
                }
            } } }
        } }
    }
}
