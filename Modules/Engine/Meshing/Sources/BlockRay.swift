import Voxel
import Minecraft
import Assets
import WorldModel
import Foundation
import simd

package struct BlockRay: Sendable {
    package let origin: SIMD3<Double>
    package let direction: SIMD3<Double>
    package var terrain = false
    package var terrainGuide: ResourceGuide?
    package var includesFluids = false
    package var entityShape: (@Sendable (WorldEntity) async throws -> EntityShape?)? = nil
    package var visible: (@Sendable (BlockPosition) -> Bool)? = nil
    package var additionalEntities: [WorldEntity] = []
    package var bounds: BlockSelection?
    package var maximumDistance = 512.0
    package var stopsAtUnavailable = false
    package var skipsContainingSolid = false
    package var isOpaqueVolume: (@Sendable (BlockState) -> Bool)?
    package var entityVisible: (@Sendable (WorldEntity) -> Bool)?
    package var placementLook: SIMD3<Double>?
    package var placementNames: Set<String> = []

    package func planePoint(y: Int,inside bounds: BlockSelection) -> BlockPosition? {
        guard origin.x.isFinite,origin.y.isFinite,origin.z.isFinite,direction.x.isFinite,direction.y.isFinite,direction.z.isFinite,
              abs(direction.y) > 1e-12 else { return nil }
        let distance = (Double(y)-origin.y)/direction.y
        guard distance >= 0,distance*simd_length(direction) <= maximumDistance else { return nil }
        let value = origin+direction*distance
        guard value.x >= Double(bounds.lower.x),value.x < Double(bounds.upper.x)+1,
              value.z >= Double(bounds.lower.z),value.z < Double(bounds.upper.z)+1 else { return nil }
        let point = BlockPosition(x: Int(floor(value.x)),y: y,z: Int(floor(value.z)))
        return bounds.contains(point) ? point : nil
    }

    package func planeHit(y: Int,inside bounds: BlockSelection) -> Hit? {
        planePoint(y: y,inside: bounds).map { Hit(position: $0+SIMD3(0,-1,0),normal: SIMD3(0,1,0)) }
    }

    package func brushPoint(placing: Bool,planeY: Int?,inside bounds: BlockSelection?,read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> BlockPosition? {
        try await brushHit(placing: placing,planeY: planeY,inside: bounds,read: read)?.position
    }

    package func brushHit(placing: Bool,planeY: Int?,inside bounds: BlockSelection?,read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Hit? {
        var ray = self
        if let bounds { ray.bounds = bounds; ray.stopsAtUnavailable = true }
        if let hit = try await ray.hit(read: read) {
            let replaces: Bool
            if placing,let column = try await read(hit.position.column) {
                let p = hit.position,state = column.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? .air
                replaces = try SurfacePlacement.canReplace(state,with: placementNames)
            } else { replaces = false }
            return Hit(position: placing && !replaces ? hit.position+hit.normal : hit.position,normal: hit.normal,
                       placement: placementSurface(normal: hit.normal,upper: surfacePoint(hit).y-Double(hit.position.y) > 0.5))
        }
        guard let bounds,let point = planePoint(y: planeY ?? bounds.lower.y,inside: bounds) else { return nil }
        guard try await read(point.column) != nil else { throw WorldError.invalid("The build plane reaches an unavailable column") }
        return Hit(position: point,normal: SIMD3(0,1,0),placement: placementSurface(normal: SIMD3(0,1,0),upper: false))
    }

    private func placementSurface(normal: SIMD3<Int>,upper: Bool) -> SurfacePlacement.Surface? {
        guard let face = BlockDirection.allCases.first(where: { $0.vector == normal }) else { return nil }
        return SurfacePlacement.Surface(normal: face,upper: upper,look: placementLook ?? direction)
    }

    package func pick(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> BlockPosition? {
        try await hit(read: read)?.position
    }

    package struct Hit: Sendable {
        package let position: BlockPosition
        package let normal: SIMD3<Int>
        package let placement: SurfacePlacement.Surface?
        package init(position: BlockPosition, normal: SIMD3<Int>,placement: SurfacePlacement.Surface? = nil) {
            self.position = position
            self.normal = normal
            self.placement = placement
        }
    }

    package enum Target: Sendable {
        case block(Hit)
        case entity(WorldEntity)
    }

    package func surfacePoint(_ hit: Hit) -> SIMD3<Double> {
        let axis = hit.normal.x != 0 ? 0 : hit.normal.y != 0 ? 1 : 2
        let plane = hit.position.vector[axis]+(hit.normal[axis] > 0 ? 1 : 0)
        guard abs(direction[axis]) > 1e-12 else { return hit.position.vector+0.5 }
        return origin+direction*((plane-origin[axis])/direction[axis])
    }

    package func hit(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Hit? {
        let traced = try await trace(read: read)
        guard terrain,let hit = traced.hit,let column = traced.columns[hit.position.column] else { return traced.hit }
        return try TerrainProfile.ground(in: column,at: hit.position,guide: terrainGuide).map { Hit(position: $0,normal: SIMD3(0,1,0)) }
    }

    package func target(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Target? {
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
        if let bounds,!bounds.contains(BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))) { return nil }
        let box = shape.map { (lower: $0.lower,upper: $0.upper) } ?? EntityBounds.box(entity)
        guard let box,let broad = distance(to: box.lower,box.upper),broad <= limit else { return nil }
        let reach = shape?.intersection(origin: origin,direction: direction) ?? (shape == nil ? broad : nil)
        guard let reach,reach <= limit else { return nil }
        if let entityVisible {
            if !entityVisible(entity) { return nil }
        } else if let visible,!visible(BlockPosition(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))) { return nil }
        return EntityIntersection(distance: reach,entity: entity)
    }

    package func distance(to lower: SIMD3<Double>,_ upper: SIMD3<Double>) -> Double? {
        guard (0..<3).allSatisfy({ origin[$0].isFinite && direction[$0].isFinite && lower[$0].isFinite && upper[$0].isFinite }),
              simd_length_squared(direction).isFinite,simd_length_squared(direction) > 0 else { return nil }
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
        let lengthSquared = simd_length_squared(direction)
        guard origin.x.isFinite,origin.y.isFinite,origin.z.isFinite,direction.x.isFinite,direction.y.isFinite,direction.z.isFinite,
              lengthSquared.isFinite,lengthSquared > 0,maximumDistance.isFinite,maximumDistance > 0,maximumDistance <= 4096,
              abs(origin.x) < WorldLimits.serializedMagnitudeExclusive,abs(origin.z) < WorldLimits.serializedMagnitudeExclusive,abs(origin.y) < 2048 else { return Trace(nil,[:],0) }
        let d = simd_normalize(direction)
        var cell = SIMD3<Int>(Int(floor(origin.x)),Int(floor(origin.y)),Int(floor(origin.z)))
        let step = SIMD3<Int>(d.x < 0 ? -1 : 1,d.y < 0 ? -1 : 1,d.z < 0 ? -1 : 1)
        var next = SIMD3<Double>.zero, increment = SIMD3<Double>.zero
        for axis in 0..<3 {
            increment[axis] = d[axis] == 0 ? .infinity : abs(1/d[axis])
            next[axis] = d[axis] == 0 ? .infinity : (Double(cell[axis]+(step[axis] > 0 ? 1 : 0))-origin[axis])/d[axis]
        }
        var fluid: Hit?
        var leavingSolid = false
        var opaqueVolumes: [BlockState:Bool] = [:]
        var enteredBounds = false
        var columns: [ColumnAddress: ChunkColumn] = [:],normal = SIMD3<Int>.zero,entered = 0.0
        for _ in 0..<(Int(maximumDistance*3)+3) {
            try Task.checkCancellation()
            let p = BlockPosition(x: cell.x,y: cell.y,z: cell.z)
            let inside = bounds?.contains(p) ?? true
            if !inside,enteredBounds { return Trace(fluid,columns,entered) }
            if inside { enteredBounds = true }
            if inside,columns[p.column] == nil {
                guard let column = try await read(p.column) else {
                    if stopAtUnknown || stopsAtUnavailable { return Trace(fluid,columns,entered) }
                    throw WorldError.invalid("The selected ray reaches an unavailable column")
                }
                columns[p.column] = column
            }
            if inside,let page = columns[p.column]?.sections[p.section],visible?(p) ?? true {
                let state = page.palette[Int(page.indices[p.index])]
                var solid = !state.isAir && !state.isOmitted && state.name != "minecraft:water" && state.name != "minecraft:lava"
                if solid,skipsContainingSolid,entered == 0 || leavingSolid,let isOpaqueVolume {
                    if let known = opaqueVolumes[state] { solid = known }
                    else { solid = isOpaqueVolume(state); opaqueVolumes[state] = solid }
                }
                if entered == 0,skipsContainingSolid { leavingSolid = solid }
                if !solid { leavingSolid = false }
                if !state.isAir && !state.isOmitted {
                    let hit = Hit(position: p,normal: normal)
                    if !includesFluids && ["minecraft:water","minecraft:lava"].contains(state.name) {
                        if fluid == nil { fluid = hit }
                    } else if !leavingSolid { return Trace(hit,columns,entered) }
                }
            } else { leavingSolid = false }
            let distance = min(next.x,next.y,next.z)
            guard distance <= maximumDistance else { return Trace(fluid,columns,maximumDistance) }
            entered = distance; normal = .zero
            for axis in 0..<3 where next[axis] <= distance+1e-10 { cell[axis] += step[axis]; next[axis] += increment[axis]; normal[axis] = -step[axis] }
        }
        return Trace(fluid,columns,entered)
    }
    package init(origin: SIMD3<Double>, direction: SIMD3<Double>, terrain: Bool = false, terrainGuide: ResourceGuide? = nil, includesFluids: Bool = false, entityShape: (@Sendable (WorldEntity) async throws -> EntityShape?)? = nil, visible: (@Sendable (BlockPosition) -> Bool)? = nil, additionalEntities: [WorldEntity] = [], bounds: BlockSelection? = nil) {
        self.origin = origin
        self.direction = direction
        self.terrain = terrain
        self.terrainGuide = terrainGuide
        self.includesFluids = includesFluids
        self.entityShape = entityShape
        self.visible = visible
        self.additionalEntities = additionalEntities
        self.bounds = bounds
    }
}
