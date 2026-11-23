import Foundation
import WorldModel

package enum BrushShape: String, CaseIterable, Sendable {
    case sphere = "Sphere"
    case box = "Box"
    case cylinder = "Cylinder"
    case disk = "Disk"
    case square = "Square"
}

package struct BrushSettings: Equatable, Sendable {
    package static let widthRange = 1...33
    package var width: Int
    package var radius: Int { width / 2 }
    package var shape: BrushShape
    package var axis: BlockAxis = .y
    package var height = 1

    package var offsets: [SIMD3<Int>] {
        let width = min(Self.widthRange.upperBound, max(Self.widthRange.lowerBound, width))
        let height = min(33, max(1, height))
        var low = SIMD3(repeating: -(width / 2))
        var high = low &+ SIMD3(repeating: width - 1)
        if shape == .cylinder || shape == .disk || shape == .square {
            let height = shape == .cylinder ? height : 1
            low[axis.index] = -(height / 2)
            high[axis.index] = low[axis.index] + height - 1
        }
        var points: [SIMD3<Int>] = []
        let radialAxes = shape == .sphere ? [] : (0..<3).filter { $0 != axis.index }
        let center = width.isMultiple(of: 2) ? 1 : 0
        for y in low.y...high.y {
            for z in low.z...high.z {
                for x in low.x...high.x {
                    let p = SIMD3(x, y, z)
                    let scaled = p &* 2 &+ SIMD3(repeating: center)
                    let distance =
                        shape == .sphere
                        ? scaled.x * scaled.x + scaled.y * scaled.y + scaled.z * scaled.z : radialAxes.reduce(0) { $0 + scaled[$1] * scaled[$1] }
                    if shape == .box || shape == .square || distance <= width * width { points.append(p) }
                }
            }
        }
        return points
    }
    package init(radius: Int, shape: BrushShape, axis: BlockAxis = .y, height: Int = 1) {
        let width: Int
        if radius < 0 {
            width = Self.widthRange.lowerBound - 1
        } else if radius > Self.widthRange.upperBound / 2 {
            width = Self.widthRange.upperBound + 1
        } else {
            width = radius * 2 + 1
        }
        self.init(width: width, shape: shape, axis: axis, height: height)
    }
    package init(width: Int, shape: BrushShape, axis: BlockAxis = .y, height: Int = 1) {
        self.width = width
        self.shape = shape
        self.axis = axis
        self.height = height
    }
}

package enum BrushFootprint {
    private struct Edge: Hashable {
        let a: SIMD3<Int>
        let b: SIMD3<Int>
    }

    package static func lines(_ settings: BrushSettings) -> [SIMD4<Float>] {
        lines(in: Set(settings.offsets.map { BlockPosition(x: $0.x, y: $0.y, z: $0.z) }), check: {}) ?? []
    }

    package static func lines(
        in cells: Set<BlockPosition>, origin: BlockPosition = .zero, pointLimit: Int = .max, check: @Sendable () throws -> Void = {}
    ) rethrows -> [SIMD4<Float>]? {
        var edges = Set<Edge>()
        for (index, position) in cells.enumerated() {
            if index & 255 == 0 { try check() }
            let cell = SIMD3(position.x, position.y, position.z)
            for axis in 0..<3 {
                for side in [0, 1] {
                    var neighbor = cell
                    neighbor[axis] += side == 0 ? -1 : 1
                    guard !cells.contains(BlockPosition(x: neighbor.x, y: neighbor.y, z: neighbor.z)) else { continue }
                    let axes = (0..<3).filter { $0 != axis }
                    var corner = cell
                    corner[axis] += side
                    for u in 0...1 {
                        for v in 0...1 {
                            var point = corner
                            point[axes[0]] += u
                            point[axes[1]] += v
                            if u == 0 {
                                var end = point
                                end[axes[0]] += 1
                                edges.insert(Edge(a: point, b: end))
                            }
                            if v == 0 {
                                var end = point
                                end[axes[1]] += 1
                                edges.insert(Edge(a: point, b: end))
                            }
                            guard edges.count <= pointLimit / 2 else { return nil }
                        }
                    }
                }
            }
        }
        return edges.flatMap {
            [
                SIMD4(Float($0.a.x - origin.x), Float($0.a.y - origin.y), Float($0.a.z - origin.z), 1),
                SIMD4(Float($0.b.x - origin.x), Float($0.b.y - origin.y), Float($0.b.z - origin.z), 1),
            ]
        }
    }
}
