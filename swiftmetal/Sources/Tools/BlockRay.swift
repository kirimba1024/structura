import Foundation
import simd

struct BlockRay: Sendable {
    let origin: SIMD3<Double>
    let direction: SIMD3<Double>

    func pick(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> BlockPosition? {
        try await hit(read: read)?.position
    }

    struct Hit: Sendable {
        let position: BlockPosition
        let normal: SIMD3<Int>
    }

    func hit(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Hit? {
        guard origin.x.isFinite,origin.y.isFinite,origin.z.isFinite,direction.x.isFinite,direction.y.isFinite,direction.z.isFinite,
              simd_length_squared(direction) > 0,abs(origin.x) < 30_000_001,abs(origin.z) < 30_000_001,abs(origin.y) < 2048 else { return nil }
        let d = simd_normalize(direction)
        var cell = SIMD3<Int>(Int(floor(origin.x)),Int(floor(origin.y)),Int(floor(origin.z)))
        let step = SIMD3<Int>(d.x < 0 ? -1 : 1,d.y < 0 ? -1 : 1,d.z < 0 ? -1 : 1)
        var next = SIMD3<Double>.zero, increment = SIMD3<Double>.zero
        for axis in 0..<3 {
            increment[axis] = d[axis] == 0 ? .infinity : abs(1/d[axis])
            next[axis] = d[axis] == 0 ? .infinity : (Double(cell[axis]+(step[axis] > 0 ? 1 : 0))-origin[axis])/d[axis]
        }
        var columns: [ColumnAddress: ChunkColumn] = [:],normal = SIMD3<Int>.zero
        for _ in 0..<1536 {
            try Task.checkCancellation()
            let p = BlockPosition(x: cell.x,y: cell.y,z: cell.z)
            if columns[p.column] == nil {
                guard let column = try await read(p.column) else { throw WorldError.invalid("The selected ray reaches an unavailable column") }
                columns[p.column] = column
            }
            if let page = columns[p.column]?.sections[p.section], !page.palette[Int(page.indices[p.index])].isAir,!page.palette[Int(page.indices[p.index])].isOmitted { return Hit(position: p,normal: normal) }
            let distance = min(next.x,next.y,next.z)
            guard distance <= 512 else { return nil }
            normal = .zero
            for axis in 0..<3 where next[axis] <= distance+1e-10 { cell[axis] += step[axis]; next[axis] += increment[axis]; normal[axis] = -step[axis] }
        }
        return nil
    }
}
