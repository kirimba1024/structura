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
    package var radius: Int
    package var shape: BrushShape
    package var axis: BlockAxis = .y
    package var height = 1

    package var offsets: [SIMD3<Int>] {
        let radius = min(16, max(0, radius))
        let height = min(33, max(1, height))
        var low = SIMD3(repeating: -radius)
        var high = SIMD3(repeating: radius)
        if shape == .cylinder || shape == .disk || shape == .square {
            let height = shape == .cylinder ? height : 1
            low[axis.index] = -(height / 2)
            high[axis.index] = low[axis.index] + height - 1
        }
        var points: [SIMD3<Int>] = []
        let radialAxes = shape == .sphere ? [] : (0..<3).filter { $0 != axis.index }
        for y in low.y...high.y {
            for z in low.z...high.z {
                for x in low.x...high.x {
                    let p = SIMD3(x, y, z)
                    let distance = shape == .sphere ? x * x + y * y + z * z : radialAxes.reduce(0) { $0 + p[$1] * p[$1] }
                    if shape == .box || shape == .square || distance <= radius * radius { points.append(p) }
                }
            }
        }
        return points
    }
    package init(radius: Int, shape: BrushShape, axis: BlockAxis = .y, height: Int = 1) {
        self.radius = radius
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
