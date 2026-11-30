import Foundation
import WorldModel

package struct TerrainHeightOutline: Sendable {
    package let id = UUID()
    package let origin: BlockPosition
    package let raised: [SIMD4<Float>]
    package let lowered: [SIMD4<Float>]

    package static func build(
        _ targets: [TerrainHeightTarget], pointLimit: Int = BrushStrokeOutline.pointLimit, check: @Sendable () throws -> Void = {}
    ) rethrows -> Self? {
        guard pointLimit > 1, let first = targets.first else { return nil }
        var raised: [SIMD2<Int>: Range<Int>] = [:]
        var lowered: [SIMD2<Int>: Range<Int>] = [:]
        var x = first.column.x
        var y = min(first.before, first.target) + 1
        var z = first.column.y
        for (index, target) in targets.enumerated() {
            if index & 63 == 0 { try check() }
            if target.before == target.target { continue }
            let bottom = min(target.before, target.target) + 1
            let top = max(target.before, target.target) + 1
            if target.before < target.target {
                raised[target.column] = bottom..<top
            } else {
                lowered[target.column] = bottom..<top
            }
            x = min(x, target.column.x)
            y = min(y, bottom)
            z = min(z, target.column.y)
        }
        guard !raised.isEmpty || !lowered.isEmpty else { return nil }
        let origin = BlockPosition(x: x, y: y, z: z)
        let limit = min(pointLimit, BrushStrokeOutline.pointLimit)
        guard let raisedLines = try lines(raised, origin: origin, limit: limit, check: check),
            let loweredLines = try lines(lowered, origin: origin, limit: limit - raisedLines.count, check: check)
        else { return nil }
        return Self(origin: origin, raised: raisedLines, lowered: loweredLines)
    }

    private static func lines(
        _ spans: [SIMD2<Int>: Range<Int>], origin: BlockPosition, limit: Int, check: @Sendable () throws -> Void
    ) rethrows -> [SIMD4<Float>]? {
        var vertices = Set<SIMD2<Int>>()
        var lines: [SIMD4<Float>] = []
        let east = SIMD2(1, 0)
        let south = SIMD2(0, 1)
        let southeast = east &+ south

        func point(_ cell: SIMD2<Int>, y: Int) -> SIMD4<Float> {
            SIMD4(Float(cell.x - origin.x), Float(y - origin.y), Float(cell.y - origin.z), 1)
        }

        func horizontal(at corner: SIMD2<Int>, along step: SIMD2<Int>, between first: Range<Int>, and second: Range<Int>?) {
            func edge(at y: Int) {
                let mask =
                    (first.contains(y - 1) ? 1 : 0) | (second?.contains(y - 1) == true ? 2 : 0)
                    | (first.contains(y) ? 4 : 0) | (second?.contains(y) == true ? 8 : 0)
                if isFold(mask) {
                    lines.append(point(corner, y: y))
                    lines.append(point(corner &+ step, y: y))
                }
            }
            edge(at: first.lowerBound)
            edge(at: first.upperBound)
            if let second {
                if second.lowerBound != first.lowerBound, second.lowerBound != first.upperBound { edge(at: second.lowerBound) }
                if second.upperBound != first.lowerBound, second.upperBound != first.upperBound { edge(at: second.upperBound) }
            }
        }

        for (index, entry) in spans.enumerated() {
            if index & 63 == 0 { try check() }
            let (cell, span) = entry
            horizontal(at: cell &+ east, along: south, between: span, and: spans[cell &+ east])
            horizontal(at: cell &+ south, along: east, between: span, and: spans[cell &+ south])
            if spans[cell &- east] == nil { horizontal(at: cell, along: south, between: span, and: nil) }
            if spans[cell &- south] == nil { horizontal(at: cell, along: east, between: span, and: nil) }
            guard lines.count <= limit else { return nil }
            vertices.insert(cell)
            vertices.insert(cell &+ east)
            vertices.insert(cell &+ south)
            vertices.insert(cell &+ southeast)
        }

        for (index, corner) in vertices.enumerated() {
            if index & 63 == 0 { try check() }
            let around = [spans[corner &- southeast], spans[corner &- south], spans[corner &- east], spans[corner]]
            let heights = Set(around.compactMap { $0 }.flatMap { [$0.lowerBound, $0.upperBound] }).sorted()
            var bottom: Int?
            for height in heights {
                var mask = 0
                for (index, span) in around.enumerated() where span?.contains(height) == true {
                    mask |= 1 << index
                }
                if isFold(mask) {
                    if bottom == nil { bottom = height }
                } else if let start = bottom {
                    lines.append(point(corner, y: start))
                    lines.append(point(corner, y: height))
                    bottom = nil
                }
            }
            guard lines.count <= limit else { return nil }
        }
        return lines
    }

    private static func isFold(_ mask: Int) -> Bool {
        let occupied = mask.nonzeroBitCount
        return occupied == 1 || occupied == 3 || mask == 0b0110 || mask == 0b1001
    }
}
