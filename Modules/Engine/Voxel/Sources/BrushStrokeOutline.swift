import Foundation
import WorldModel

package struct BrushStrokeOutline: Sendable {
    package enum Shape: Equatable, Sendable { case surface, volume }
    package static let pointLimit = 32_768
    package let id = UUID()
    package let origin: BlockPosition
    package let lines: [SIMD4<Float>]
    package let footprint: Set<SIMD2<Int>>
    package var columns: Int { footprint.count }
    package let simplified: Bool
    package let shape: Shape
    package let erase: Bool
    package var byteCount: Int { lines.count * MemoryLayout<SIMD4<Float>>.stride }

    package static func build(
        _ cells: Set<BlockPosition>, shape: Shape = .surface, erase: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws -> Self? {
        guard let first = cells.first else { return nil }
        var columns: [SIMD2<Int>: Int] = [:]
        var low = first
        var high = first
        for (index, cell) in cells.enumerated() {
            if index & 4095 == 0 { try check() }
            let key = SIMD2(cell.x, cell.z)
            columns[key] = max(columns[key] ?? cell.y, cell.y)
            low = BlockPosition(x: min(low.x, cell.x), y: min(low.y, cell.y), z: min(low.z, cell.z))
            high = BlockPosition(x: max(high.x, cell.x), y: max(high.y, cell.y), z: max(high.z, cell.z))
        }
        var lines: [SIMD4<Float>] = []
        func point(_ x: Int, _ y: Int, _ z: Int) -> SIMD4<Float> { SIMD4(Float(x - low.x), Float(y - low.y), Float(z - low.z), 1) }
        if shape == .volume {
            if let lines = try BrushFootprint.lines(in: cells, origin: low, pointLimit: pointLimit, check: check) {
                return Self(origin: low, lines: lines, footprint: Set(columns.keys), simplified: false, shape: shape, erase: erase)
            }
            let upper = SIMD3(high.x + 1, high.y + 1, high.z + 1)
            let lower = SIMD3(low.x, low.y, low.z)
            for axis in 0..<3 {
                let tangents = (0..<3).filter { $0 != axis }
                for a in 0...1 {
                    for b in 0...1 {
                        var start = lower
                        start[tangents[0]] = a == 0 ? lower[tangents[0]] : upper[tangents[0]]
                        start[tangents[1]] = b == 0 ? lower[tangents[1]] : upper[tangents[1]]
                        var end = start
                        end[axis] = upper[axis]
                        lines += [point(start.x, start.y, start.z), point(end.x, end.y, end.z)]
                    }
                }
            }
            return Self(origin: low, lines: lines, footprint: Set(columns.keys), simplified: true, shape: shape, erase: erase)
        }
        for (index, entry) in columns.enumerated() {
            if index & 4095 == 0 { try check() }
            let (cell, y) = entry
            let x = cell.x
            let z = cell.y
            let candidates: [(SIMD2<Int>, SIMD4<Float>, SIMD4<Float>)] = [
                (SIMD2(x - 1, z), point(x, y + 1, z), point(x, y + 1, z + 1)),
                (SIMD2(x + 1, z), point(x + 1, y + 1, z), point(x + 1, y + 1, z + 1)),
                (SIMD2(x, z - 1), point(x, y + 1, z), point(x + 1, y + 1, z)),
                (SIMD2(x, z + 1), point(x, y + 1, z + 1), point(x + 1, y + 1, z + 1)),
            ]
            for (neighbor, a, b) in candidates where columns[neighbor] != y {
                if lines.count + 2 > pointLimit {
                    let a = point(low.x, high.y + 1, low.z)
                    let b = point(high.x + 1, high.y + 1, low.z)
                    let c = point(high.x + 1, high.y + 1, high.z + 1)
                    let d = point(low.x, high.y + 1, high.z + 1)
                    return Self(origin: low, lines: [a, b, b, c, c, d, d, a], footprint: Set(columns.keys), simplified: true, shape: shape, erase: erase)
                }
                lines.append(a)
                lines.append(b)
            }
        }
        return Self(origin: low, lines: lines, footprint: Set(columns.keys), simplified: false, shape: shape, erase: erase)
    }
}
