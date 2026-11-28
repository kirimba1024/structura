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
        let start: SIMD3<Int>
        let axis: Int
    }

    package static func lines(_ settings: BrushSettings) -> [SIMD4<Float>] {
        lines(in: Set(settings.offsets.map { BlockPosition(x: $0.x, y: $0.y, z: $0.z) }), check: {}) ?? []
    }

    package static func lines(
        in cells: Set<BlockPosition>, origin: BlockPosition = .zero, pointLimit: Int = .max, check: @Sendable () throws -> Void = {}
    ) rethrows -> [SIMD4<Float>]? {
        var edges = Set<Edge>()
        let tangents = [(1, 2), (0, 2), (0, 1)]
        let sides = [-1, 1]
        func contains(_ cell: SIMD3<Int>) -> Bool {
            cells.contains(BlockPosition(x: cell.x, y: cell.y, z: cell.z))
        }
        for (index, position) in cells.enumerated() {
            if index & 255 == 0 { try check() }
            let cell = SIMD3(position.x, position.y, position.z)
            for (axis, (u, v)) in tangents.enumerated() {
                for side in sides {
                    var neighbor = cell
                    neighbor[axis] += side
                    guard !contains(neighbor) else { continue }
                    var corner = cell
                    if side > 0 { corner[axis] += 1 }
                    for (across, along) in [(u, v), (v, u)] {
                        for edgeSide in sides {
                            var adjacent = cell
                            adjacent[across] += edgeSide
                            if contains(adjacent) {
                                var diagonal = neighbor
                                diagonal[across] += edgeSide
                                if !contains(diagonal) { continue }
                            }
                            var start = corner
                            if edgeSide > 0 { start[across] += 1 }
                            edges.insert(Edge(start: start, axis: along))
                            guard edges.count <= pointLimit / 2 else { return nil }
                        }
                    }
                }
            }
        }
        var lines: [SIMD4<Float>] = []
        lines.reserveCapacity(edges.count * 2)
        let offset = SIMD3(origin.x, origin.y, origin.z)
        for edge in edges {
            let start = edge.start &- offset
            var end = start
            end[edge.axis] += 1
            lines.append(SIMD4(Float(start.x), Float(start.y), Float(start.z), 1))
            lines.append(SIMD4(Float(end.x), Float(end.y), Float(end.z), 1))
        }
        return lines
    }
}
