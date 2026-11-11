import Foundation
import Minecraft

extension BlockPosition {
    package var column: ColumnAddress { ColumnAddress(x: floorDiv(x, ChunkLayout.side), z: floorDiv(z, ChunkLayout.side)) }
    package var section: Int { floorDiv(y, ChunkLayout.side) }
    package var vector: SIMD3<Double> { SIMD3(Double(x), Double(y), Double(z)) }
    package var index: Int { (x & ChunkLayout.localMask) + (z & ChunkLayout.localMask) * ChunkLayout.side + (y & ChunkLayout.localMask) * ChunkLayout.layer }
}

package struct BlockSelection: Equatable, Codable, Sendable {
    package let lower: BlockPosition
    package let upper: BlockPosition

    package init(_ a: BlockPosition, _ b: BlockPosition) {
        lower = BlockPosition(x: min(a.x, b.x), y: min(a.y, b.y), z: min(a.z, b.z))
        upper = BlockPosition(x: max(a.x, b.x), y: max(a.y, b.y), z: max(a.z, b.z))
    }

    private static func span(_ lower: Int, _ upper: Int) -> Int {
        let difference = upper.subtractingReportingOverflow(lower)
        let count = difference.partialValue.addingReportingOverflow(1)
        return difference.overflow || count.overflow ? Int.max : count.partialValue
    }
    package var dimensions: SIMD3<Int> { SIMD3(Self.span(lower.x, upper.x), Self.span(lower.y, upper.y), Self.span(lower.z, upper.z)) }
    package var columnCount: Int {
        let count = Self.span(lower.column.x, upper.column.x).multipliedReportingOverflow(by: Self.span(lower.column.z, upper.column.z))
        return count.overflow ? Int.max : count.partialValue
    }
    package var volume: Int {
        let d = dimensions
        let horizontal = d.x.multipliedReportingOverflow(by: d.z)
        guard d.min() > 0, !horizontal.overflow else { return Int.max }
        let total = horizontal.partialValue.multipliedReportingOverflow(by: d.y)
        return total.overflow ? Int.max : total.partialValue
    }
    package var description: String {
        let d = dimensions
        let count = volume
        return "\(d.x) × \(d.y) × \(d.z) · \(count == Int.max ? "more than " : "")\(count.formatted()) blocks"
    }
    package var columns: [ColumnAddress] {
        (lower.column.z...upper.column.z).flatMap { z in (lower.column.x...upper.column.x).map { ColumnAddress(x: $0, z: z) } }
    }
    package func contains(_ p: BlockPosition) -> Bool {
        p.x >= lower.x && p.x <= upper.x && p.y >= lower.y && p.y <= upper.y && p.z >= lower.z && p.z <= upper.z
    }
    package func union(_ other: Self) -> Self {
        Self(
            BlockPosition(x: min(lower.x, other.lower.x), y: min(lower.y, other.lower.y), z: min(lower.z, other.lower.z)),
            BlockPosition(x: max(upper.x, other.upper.x), y: max(upper.y, other.upper.y), z: max(upper.z, other.upper.z)))
    }
    package func validateRange() throws {
        guard CoordinateLimits.contains(lower), CoordinateLimits.contains(upper), lower.x <= upper.x, lower.y <= upper.y, lower.z <= upper.z else {
            throw WorldError.invalid("Select blocks within X/Z −30,000,000…30,000,000 and Y −2048…2047 (both selected corners are included)")
        }
    }

    package func validateDocument() throws {
        try validateRange()
        let d = dimensions
        guard d.x <= DocumentLimits.cells / d.z / d.y, columnCount <= DocumentLimits.columns else {
            throw WorldError.invalid(
                "A document supports up to \(DocumentLimits.cells.formatted()) blocks across \(DocumentLimits.columns.formatted()) chunk columns")
        }
    }
}
