import Foundation

extension BlockPosition {
    var column: ColumnAddress { ColumnAddress(x: floorDiv(x,16),z: floorDiv(z,16)) }
    var section: Int { floorDiv(y,16) }
    var vector: SIMD3<Double> { SIMD3(Double(x),Double(y),Double(z)) }
    var index: Int { (x & 15)+(z & 15)*16+(y & 15)*256 }
}

struct BlockSelection: Equatable, Codable, Sendable {
    let lower: BlockPosition
    let upper: BlockPosition

    init(_ a: BlockPosition,_ b: BlockPosition) {
        lower = BlockPosition(x: min(a.x,b.x),y: min(a.y,b.y),z: min(a.z,b.z))
        upper = BlockPosition(x: max(a.x,b.x),y: max(a.y,b.y),z: max(a.z,b.z))
    }

    var dimensions: SIMD3<Int> { SIMD3(upper.x-lower.x+1,upper.y-lower.y+1,upper.z-lower.z+1) }
    var volume: Int {
        let d = dimensions,horizontal = d.x.multipliedReportingOverflow(by: d.z)
        guard !horizontal.overflow else { return Int.max }
        let total = horizontal.partialValue.multipliedReportingOverflow(by: d.y)
        return total.overflow ? Int.max : total.partialValue
    }
    var description: String {
        let d = dimensions,count = volume
        return "\(d.x) × \(d.y) × \(d.z) · \(count == Int.max ? "more than " : "")\(count.formatted()) blocks"
    }
    var columns: [ColumnAddress] {
        (lower.column.z...upper.column.z).flatMap { z in (lower.column.x...upper.column.x).map { ColumnAddress(x: $0,z: z) } }
    }
    func contains(_ p: BlockPosition) -> Bool {
        p.x >= lower.x && p.x <= upper.x && p.y >= lower.y && p.y <= upper.y && p.z >= lower.z && p.z <= upper.z
    }
    func validateRange() throws {
        guard lower.x >= -30_000_000,upper.x <= 30_000_000,lower.z >= -30_000_000,upper.z <= 30_000_000,
              lower.y >= -2048,upper.y < 2048,lower.x <= upper.x,lower.y <= upper.y,lower.z <= upper.z else {
            throw WorldError.invalid("Select blocks inside the supported height range (−2048…2047)")
        }
    }

    func validateDocument() throws {
        try validateRange()
        let d = dimensions,columns = (upper.column.x-lower.column.x+1)*(upper.column.z-lower.column.z+1)
        guard d.x <= BlockClipboard.cellLimit/d.z/d.y,columns <= 4096 else {
            throw WorldError.invalid("A document supports up to \(BlockClipboard.cellLimit.formatted()) blocks across 4,096 columns")
        }
    }

    func validateEdit() throws {
        try validateRange()
        let d = dimensions
        guard d.x <= EditLimits.cells,d.z <= EditLimits.cells,volume <= EditLimits.cells,
              (upper.column.x-lower.column.x+1)*(upper.column.z-lower.column.z+1) <= EditLimits.selectionColumns else {
            throw WorldError.invalid("This editing preview supports up to \(EditLimits.cells.formatted()) blocks across \(EditLimits.selectionColumns) columns")
        }
    }
}
