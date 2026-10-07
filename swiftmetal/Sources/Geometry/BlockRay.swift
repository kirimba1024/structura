import Foundation
import simd

struct BlockRay: Sendable {
    let origin: SIMD3<Double>
    let direction: SIMD3<Double>
    var terrain = false
    var terrainGuide: ResourceGuide?
    var includesFluids = false
    var entityShape: (@Sendable (WorldEntity) async throws -> EntityShape?)? = nil
    var visible: (@Sendable (BlockPosition) -> Bool)? = nil
    var additionalEntities: [WorldEntity] = []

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

    func surfacePoint(_ hit: Hit) -> SIMD3<Double> {
        let axis = hit.normal.x != 0 ? 0 : hit.normal.y != 0 ? 1 : 2
        let plane = hit.position.vector[axis]+(hit.normal[axis] > 0 ? 1 : 0)
        guard abs(direction[axis]) > 1e-12 else { return hit.position.vector+0.5 }
        return origin+direction*((plane-origin[axis])/direction[axis])
    }

    func hit(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Hit? {
        let traced = try await trace(read: read)
        guard terrain,let hit = traced.hit,let column = traced.columns[hit.position.column] else { return traced.hit }
        return try TerrainProfile.ground(in: column,at: hit.position,guide: terrainGuide).map { Hit(position: $0,normal: SIMD3(0,1,0)) }
    }

    func target(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Target? {
        let traced = try await trace(read: read,stopAtUnknown: true)
        var columns = traced.columns,visited = Set(columns.keys)
        for address in traced.columns.keys {
            for x in -1...1 { for z in -1...1 {
                let neighbor = ColumnAddress(x: address.x+x,z: address.z+z)
                guard visited.insert(neighbor).inserted else { continue }
                let lower = SIMD3<Double>(Double(neighbor.x*16-8),-2048,Double(neighbor.z*16-8))
                let upper = SIMD3<Double>(Double(neighbor.x*16+24),2048,Double(neighbor.z*16+24))
                guard let reach = distance(to: lower,upper),reach <= traced.distance else { continue }
                if let column = try await read(neighbor) { columns[neighbor] = column }
            } }
        }
        let candidates = columns.values.flatMap(\.entities)+additionalEntities
        var nearest: EntityIntersection?
        for entity in candidates {
            try Task.checkCancellation()
            if let candidate = try await intersect(entity,limit: traced.distance),nearest.map({ candidate.distance < $0.distance }) ?? true {
                nearest = candidate
            }
        }
        if let nearest { return .entity(nearest.entity) }
        return traced.hit.map { .block($0) }
    }

    private final class EntityIntersection: Sendable {
        let distance: Double
        let entity: WorldEntity
        init(distance: Double,entity: WorldEntity) { self.distance = distance; self.entity = entity }
    }

    private func intersect(_ entity: WorldEntity,limit: Double) async throws -> EntityIntersection? {
        guard let approximate = EntityBounds.box(entity) else { return nil }
        let padding = min(32,max(1,simd_length(approximate.upper-approximate.lower)/2))
        guard let possible = distance(to: approximate.lower-SIMD3(repeating: padding),approximate.upper+SIMD3(repeating: padding)),possible <= limit else { return nil }
        let shape = try await entityShape?(entity)
        return intersection(entity,shape: shape,limit: limit)
    }

    private func intersection(_ entity: WorldEntity,shape: EntityShape?,limit: Double) -> EntityIntersection? {
        let box = shape.map { (lower: $0.lower,upper: $0.upper) } ?? EntityBounds.box(entity)
        guard let box,let broad = distance(to: box.lower,box.upper),broad <= limit else { return nil }
        let reach = shape?.intersection(origin: origin,direction: direction) ?? (shape == nil ? broad : nil)
        guard let reach,reach <= limit else { return nil }
        if let visible,!visible(BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))) { return nil }
        return EntityIntersection(distance: reach,entity: entity)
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

    private final class Trace: Sendable {
        let hit: Hit?
        let columns: [ColumnAddress: ChunkColumn]
        let distance: Double
        init(_ hit: Hit?,_ columns: [ColumnAddress: ChunkColumn],_ distance: Double) {
            self.hit = hit; self.columns = columns; self.distance = distance
        }
    }

    private func trace(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?,stopAtUnknown: Bool = false) async throws -> Trace {
        guard origin.x.isFinite,origin.y.isFinite,origin.z.isFinite,direction.x.isFinite,direction.y.isFinite,direction.z.isFinite,
              simd_length_squared(direction) > 0,abs(origin.x) < 30_000_001,abs(origin.z) < 30_000_001,abs(origin.y) < 2048 else { return Trace(nil,[:],0) }
        let d = simd_normalize(direction)
        var cell = SIMD3<Int>(Int(floor(origin.x)),Int(floor(origin.y)),Int(floor(origin.z)))
        let step = SIMD3<Int>(d.x < 0 ? -1 : 1,d.y < 0 ? -1 : 1,d.z < 0 ? -1 : 1)
        var next = SIMD3<Double>.zero, increment = SIMD3<Double>.zero
        for axis in 0..<3 {
            increment[axis] = d[axis] == 0 ? .infinity : abs(1/d[axis])
            next[axis] = d[axis] == 0 ? .infinity : (Double(cell[axis]+(step[axis] > 0 ? 1 : 0))-origin[axis])/d[axis]
        }
        var fluid: Hit?
        var columns: [ColumnAddress: ChunkColumn] = [:],normal = SIMD3<Int>.zero,entered = 0.0
        for _ in 0..<1536 {
            try Task.checkCancellation()
            let p = BlockPosition(x: cell.x,y: cell.y,z: cell.z)
            if columns[p.column] == nil {
                guard let column = try await read(p.column) else {
                    if stopAtUnknown { return Trace(fluid,columns,entered) }
                    throw WorldError.invalid("The selected ray reaches an unavailable column")
                }
                columns[p.column] = column
            }
            if let page = columns[p.column]?.sections[p.section],visible?(p) ?? true {
                let state = page.palette[Int(page.indices[p.index])]
                if !state.isAir && !state.isOmitted {
                    let hit = Hit(position: p,normal: normal)
                    if !includesFluids && ["minecraft:water","minecraft:lava"].contains(state.name) {
                        if fluid == nil { fluid = hit }
                    } else { return Trace(hit,columns,entered) }
                }
            }
            let distance = min(next.x,next.y,next.z)
            guard distance <= 512 else { return Trace(fluid,columns,512) }
            entered = distance; normal = .zero
            for axis in 0..<3 where next[axis] <= distance+1e-10 { cell[axis] += step[axis]; next[axis] += increment[axis]; normal[axis] = -step[axis] }
        }
        return Trace(fluid,columns,entered)
    }
}
