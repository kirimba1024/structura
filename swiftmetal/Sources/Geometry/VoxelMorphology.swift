import Foundation

enum VoxelMorphology {
    static let unreachable = Int32.max

    static func squaredDistances(to features: [Bool],size: SIMD3<Int>) -> [Int32] {
        var distances = features.map { $0 ? 0 : unreachable },untracked: [Int32] = []
        for axis in [0,2,1] where size[axis] > 1 { transform(&distances,nearest: &untracked,size: size,axis: axis) }
        return distances
    }

    static func nearestFeatures(_ features: [Bool],size: SIMD3<Int>) -> [Int32] {
        var distances = features.map { $0 ? 0 : unreachable },nearest = features.indices.map { features[$0] ? Int32($0) : -1 }
        for axis in [0,2,1] where size[axis] > 1 { transform(&distances,nearest: &nearest,size: size,axis: axis) }
        return nearest
    }

    static func dilated(_ mask: [Bool],size: SIMD3<Int>,radius: Double) -> [Bool] {
        guard radius > 0,mask.contains(true) else { return mask }
        return squaredDistances(to: mask,size: size).map { Double($0) <= radius*radius }
    }

    static func eroded(_ mask: [Bool],size: SIMD3<Int>,radius: Double) -> [Bool] {
        guard radius > 0 else { return mask }
        return squaredDistances(to: mask.map { !$0 },size: size).map { Double($0) > radius*radius }
    }

    static func closed(_ mask: [Bool],size: SIMD3<Int>,radius: Double) -> [Bool] {
        eroded(dilated(mask,size: size,radius: radius),size: size,radius: radius)
    }

    static func filledHoles(_ mask: [Bool],size: SIMD3<Int>,axes: [Int] = [0,1,2]) -> [Bool] {
        let strides = SIMD3(1,size.x*size.z,size.x)
        var outside = [Bool](repeating: false,count: mask.count),queue: [Int] = []
        for i in mask.indices where !mask[i] {
            let p = SIMD3(i%size.x,i/(size.x*size.z),i/size.x%size.z)
            if axes.contains(where: { p[$0] == 0 || p[$0] == size[$0]-1 }) { outside[i] = true; queue.append(i) }
        }
        var cursor = 0
        while cursor < queue.count {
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

    private static func transform(_ distances: inout [Int32],nearest: inout [Int32],size: SIMD3<Int>,axis: Int) {
        let count = size[axis],stride = [1,size.x*size.z,size.x][axis],plane = size.x*size.z,tracking = !nearest.isEmpty
        var line = [Int64](repeating: 0,count: count),features = [Int32](repeating: 0,count: count)
        var sites = [Int](repeating: 0,count: count),bounds = [Double](repeating: 0,count: count+1)
        distances.withUnsafeMutableBufferPointer { distances in nearest.withUnsafeMutableBufferPointer { nearest in
            for y in 0..<(axis == 1 ? 1 : size.y) { for z in 0..<(axis == 2 ? 1 : size.z) { for x in 0..<(axis == 0 ? 1 : size.x) {
                let start = x+z*size.x+y*plane
                var k = -1
                for q in 0..<count {
                    let value = distances[start+q*stride]
                    line[q] = Int64(value)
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
                    while bounds[k+1] < Double(q) { k += 1 }
                    let site = sites[k],offset = Int64(q-site)
                    distances[start+q*stride] = Int32(offset*offset+line[site])
                    if tracking { nearest[start+q*stride] = features[site] }
                }
            } } }
        } }
    }
}
