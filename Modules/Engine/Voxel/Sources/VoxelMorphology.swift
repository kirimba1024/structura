import Foundation

package enum VoxelMorphology {
    package static let unreachable = Int64.max

    package static func squaredDistances(to features: [Bool], size: SIMD3<Int>, check: @Sendable () throws -> Void = {}) rethrows -> [Int64] {
        try check()
        var distances = features.map { $0 ? 0 : unreachable }
        var unusedNearest: [Int32] = []
        for axis in [0, 2, 1] where size[axis] > 1 { try transform(&distances, nearest: &unusedNearest, size: size, axis: axis, check: check) }
        return distances
    }

    package static func nearestFeatures(_ features: [Bool], size: SIMD3<Int>, check: @Sendable () throws -> Void = {}) rethrows -> [Int32] {
        try check()
        var distances = features.map { $0 ? 0 : unreachable }
        var nearest = features.indices.map { features[$0] ? Int32($0) : -1 }
        for axis in [0, 2, 1] where size[axis] > 1 { try transform(&distances, nearest: &nearest, size: size, axis: axis, check: check) }
        return nearest
    }

    package static func dilated(_ mask: [Bool], size: SIMD3<Int>, radius: Double, check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try check()
        guard radius > 0, mask.contains(true) else { return mask }
        return try squaredDistances(to: mask, size: size, check: check).map { Double($0) <= radius * radius }
    }

    package static func eroded(_ mask: [Bool], size: SIMD3<Int>, radius: Double, check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try check()
        guard radius > 0 else { return mask }
        return try squaredDistances(to: mask.map { !$0 }, size: size, check: check).map { Double($0) > radius * radius }
    }

    package static func closed(_ mask: [Bool], size: SIMD3<Int>, radius: Double, check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        try eroded(dilated(mask, size: size, radius: radius, check: check), size: size, radius: radius, check: check)
    }

    package static func filledHoles(_ mask: [Bool], size: SIMD3<Int>, axes: [Int] = [0, 1, 2], check: @Sendable () throws -> Void = {}) rethrows -> [Bool] {
        let strides = SIMD3(1, size.x * size.z, size.x)
        var exteriorAir = [Bool](repeating: false, count: mask.count)
        var queue: [Int] = []
        for index in mask.indices {
            if index & 4095 == 0 { try check() }
            guard !mask[index] else { continue }
            let position = SIMD3(index % size.x, index / (size.x * size.z), index / size.x % size.z)
            if axes.contains(where: { position[$0] == 0 || position[$0] == size[$0] - 1 }) {
                exteriorAir[index] = true
                queue.append(index)
            }
        }
        var cursor = 0
        while cursor < queue.count {
            if cursor & 4095 == 0 { try check() }
            let index = queue[cursor]
            cursor += 1
            let position = SIMD3(index % size.x, index / (size.x * size.z), index / size.x % size.z)
            for axis in axes {
                for step in [-1, 1] where (0..<size[axis]).contains(position[axis] + step) {
                    let neighborIndex = index + step * strides[axis]
                    if !mask[neighborIndex] && !exteriorAir[neighborIndex] {
                        exteriorAir[neighborIndex] = true
                        queue.append(neighborIndex)
                    }
                }
            }
        }
        return mask.indices.map { mask[$0] || !exteriorAir[$0] }
    }

    private static func transform(_ distances: inout [Int64], nearest: inout [Int32], size: SIMD3<Int>, axis: Int, check: @Sendable () throws -> Void) rethrows
    {
        let lineLength = size[axis]
        let stride = [1, size.x * size.z, size.x][axis]
        let plane = size.x * size.z
        let tracksNearest = !nearest.isEmpty
        var lineDistances = [Int64](repeating: 0, count: lineLength)
        var lineFeatures = [Int32](repeating: 0, count: lineLength)
        var candidateSites = [Int](repeating: 0, count: lineLength)
        var intersectionBounds = [Double](repeating: 0, count: lineLength + 1)
        var processedLines = 0
        try distances.withUnsafeMutableBufferPointer { distances in
            try nearest.withUnsafeMutableBufferPointer { nearest in
                for y in 0..<(axis == 1 ? 1 : size.y) {
                    for z in 0..<(axis == 2 ? 1 : size.z) {
                        for x in 0..<(axis == 0 ? 1 : size.x) {
                            if processedLines & 255 == 0 { try check() }
                            processedLines += 1
                            let lineStart = x + z * size.x + y * plane
                            var candidateIndex = -1
                            for position in 0..<lineLength {
                                if position > 0 && position & 4095 == 0 { try check() }
                                let distance = distances[lineStart + position * stride]
                                lineDistances[position] = distance
                                if tracksNearest { lineFeatures[position] = nearest[lineStart + position * stride] }
                                guard distance != unreachable else { continue }
                                var intersection = -Double.infinity
                                while candidateIndex >= 0 {
                                    let previousSite = candidateSites[candidateIndex]
                                    intersection =
                                        Double(
                                            lineDistances[position] + Int64(position * position) - lineDistances[previousSite]
                                                - Int64(previousSite * previousSite)) / Double(2 * (position - previousSite))
                                    if intersection > intersectionBounds[candidateIndex] { break }
                                    candidateIndex -= 1
                                }
                                candidateIndex += 1
                                candidateSites[candidateIndex] = position
                                intersectionBounds[candidateIndex] = candidateIndex == 0 ? -.infinity : intersection
                                intersectionBounds[candidateIndex + 1] = .infinity
                            }
                            guard candidateIndex >= 0 else { continue }
                            candidateIndex = 0
                            for position in 0..<lineLength {
                                if position > 0 && position & 4095 == 0 { try check() }
                                while intersectionBounds[candidateIndex + 1] < Double(position) { candidateIndex += 1 }
                                let nearestSite = candidateSites[candidateIndex]
                                let delta = Int64(position - nearestSite)
                                distances[lineStart + position * stride] = delta * delta + lineDistances[nearestSite]
                                if tracksNearest { nearest[lineStart + position * stride] = lineFeatures[nearestSite] }
                            }
                        }
                    }
                }
            }
        }
    }
}
