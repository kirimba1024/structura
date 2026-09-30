import Foundation
import simd

struct BlockRay: Sendable {
    let origin: SIMD3<Double>
    let direction: SIMD3<Double>
    var visible: (@Sendable (BlockPosition) -> Bool)? = nil

    func pick(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> BlockPosition? {
        try await hit(read: read)?.position
    }

    struct Hit: Sendable {
        let position: BlockPosition
        let normal: SIMD3<Int>
    }

    enum Target: Sendable {
        case block(Hit)
        case entity(WorldEntity)
    }

    func hit(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Hit? {
        try await trace(read: read).hit
    }

    func target(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Target? {
        let traced = try await trace(read: read)
        var nearest: (distance: Double,entity: WorldEntity)?
        for column in traced.columns.values {
            for entity in column.entities {
                guard let box = EntityBounds.box(entity),let reach = self.distance(to: box.lower,box.upper),reach <= traced.distance else { continue }
                if let visible,!visible(BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))) { continue }
                if nearest.map({ reach < $0.distance }) ?? true { nearest = (reach,entity) }
            }
        }
        if let nearest { return .entity(nearest.entity) }
        return traced.hit.map { .block($0) }
    }

    func distance(to lower: SIMD3<Double>,_ upper: SIMD3<Double>) -> Double? {
        let d = simd_normalize(direction)
        var near = -Double.infinity,far = Double.infinity
        for axis in 0..<3 {
            if abs(d[axis]) < 1e-12 {
                guard origin[axis] >= lower[axis],origin[axis] <= upper[axis] else { return nil }
                continue
            }
            let a = (lower[axis]-origin[axis])/d[axis],b = (upper[axis]-origin[axis])/d[axis]
            near = max(near,min(a,b)); far = min(far,max(a,b))
        }
        guard far >= max(0,near) else { return nil }
        return max(0,near)
    }

    private func trace(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> (hit: Hit?,columns: [ColumnAddress: ChunkColumn],distance: Double) {
        guard origin.x.isFinite,origin.y.isFinite,origin.z.isFinite,direction.x.isFinite,direction.y.isFinite,direction.z.isFinite,
              simd_length_squared(direction) > 0,abs(origin.x) < 30_000_001,abs(origin.z) < 30_000_001,abs(origin.y) < 2048 else { return (nil,[:],0) }
        let d = simd_normalize(direction)
        var cell = SIMD3<Int>(Int(floor(origin.x)),Int(floor(origin.y)),Int(floor(origin.z)))
        let step = SIMD3<Int>(d.x < 0 ? -1 : 1,d.y < 0 ? -1 : 1,d.z < 0 ? -1 : 1)
        var next = SIMD3<Double>.zero, increment = SIMD3<Double>.zero
        for axis in 0..<3 {
            increment[axis] = d[axis] == 0 ? .infinity : abs(1/d[axis])
            next[axis] = d[axis] == 0 ? .infinity : (Double(cell[axis]+(step[axis] > 0 ? 1 : 0))-origin[axis])/d[axis]
        }
        var columns: [ColumnAddress: ChunkColumn] = [:],normal = SIMD3<Int>.zero,entered = 0.0
        for _ in 0..<1536 {
            try Task.checkCancellation()
            let p = BlockPosition(x: cell.x,y: cell.y,z: cell.z)
            if columns[p.column] == nil {
                guard let column = try await read(p.column) else { throw WorldError.invalid("The selected ray reaches an unavailable column") }
                columns[p.column] = column
            }
            if let page = columns[p.column]?.sections[p.section],visible?(p) ?? true {
                let state = page.palette[Int(page.indices[p.index])]
                if !state.isAir && !state.isOmitted { return (Hit(position: p,normal: normal),columns,entered) }
            }
            let distance = min(next.x,next.y,next.z)
            guard distance <= 512 else { return (nil,columns,512) }
            entered = distance; normal = .zero
            for axis in 0..<3 where next[axis] <= distance+1e-10 { cell[axis] += step[axis]; next[axis] += increment[axis]; normal[axis] = -step[axis] }
        }
        return (nil,columns,entered)
    }
}
