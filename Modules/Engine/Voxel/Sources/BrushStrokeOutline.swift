import Foundation
import WorldModel

package struct BrushStrokeOutline: Sendable {
    package static let pointLimit = 32_768
    package let id = UUID()
    package let origin: BlockPosition
    package let lines: [SIMD4<Float>]
    package let footprint: Set<SIMD2<Int>>
    package var columns: Int { footprint.count }
    package let simplified: Bool
    package var byteCount: Int { lines.count * MemoryLayout<SIMD4<Float>>.stride }

    package static func build(_ cells: Set<BlockPosition>, check: @Sendable () throws -> Void = {}) throws -> Self? {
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
                    return Self(origin: low, lines: [a, b, b, c, c, d, d, a], footprint: Set(columns.keys), simplified: true)
                }
                lines.append(a)
                lines.append(b)
            }
        }
        return Self(origin: low, lines: lines, footprint: Set(columns.keys), simplified: false)
    }
}
