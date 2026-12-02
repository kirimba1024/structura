import Assets
import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel
import simd

package struct BlockRay: Sendable {
    package let origin: SIMD3<Double>
    package let direction: SIMD3<Double>
    package var terrain = false
    package var terrainGuide: ResourceGuide?
    package var terrainCatalog: Result<BlockCatalog, Error>?
    package var includesFluids = false
    package var entityShape: (@Sendable (WorldEntity) async throws -> EntityShape?)? = nil
    package var visible: (@Sendable (BlockPosition) -> Bool)? = nil
    package var additionalEntities: [WorldEntity] = []
    package var entityColumns: (@Sendable (BlockRay, Double) -> [ColumnAddress])?
    package var bounds: BlockSelection?
    package var maximumDistance = 512.0
    package var stopsAtUnavailable = false
    package var skipsContainingSolid = false
    package var isOpaqueVolume: (@Sendable (BlockState) -> Bool)?
    package var entityVisible: (@Sendable (WorldEntity) -> Bool)?
    package var entityFilter: (@Sendable (WorldEntity) -> Bool)?
    package var placementLook: SIMD3<Double>?
    package var placementNames: Set<String> = []

    package func pick(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> BlockPosition? {
        try await hit(read: read)?.position
    }

    package struct Hit: Sendable {
        package let position: BlockPosition
        package let normal: SIMD3<Int>
        package let placement: SurfacePlacement.Surface?
        package init(position: BlockPosition, normal: SIMD3<Int>, placement: SurfacePlacement.Surface? = nil) {
            self.position = position
            self.normal = normal
            self.placement = placement
        }
    }

    package enum Target: Sendable {
        case block(Hit)
        case entity(WorldEntity)
    }

    package struct UnavailableColumn: LocalizedError, Sendable {
        package let column: ColumnAddress
        package var errorDescription: String? { "The selected ray reaches an unavailable column" }
    }

    package func hit(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Hit? {
        try await hitWithColumn(read: read)?.hit
    }

    package func hitWithColumn(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> (hit: Hit, column: ChunkColumn?)? {
        let traced = try await trace(read: read)
        guard let hit = traced.hit else { return nil }
        let column = traced.columns[hit.position.column]
        guard terrain, let column else { return (hit, column) }
        return try TerrainProfile.ground(in: column, at: hit.position, guide: terrainGuide, catalog: terrainCatalog?.get()).map {
            (Hit(position: $0, normal: SIMD3(0, 1, 0)), column)
        }
    }

    package func target(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?) async throws -> Target? {
        try await targetDetails(read: read)?.target
    }

    package func targetDetails(
        read: @Sendable (ColumnAddress) async throws -> ChunkColumn?
    ) async throws -> (target: Target, column: ChunkColumn?, shape: EntityShape?, distance: Double)? {
        let traced = try await trace(read: read, stopAtUnknown: true)
        var columns = traced.columns
        var visited = Set(columns.keys)
        var ownerFailure: WorldError?
        let owners: [ColumnAddress]
        if let entityColumns {
            owners = entityColumns(self, traced.distance)
        } else {
            owners = traced.columns.keys.sorted().flatMap { address in
                (-1...1).flatMap { x in (-1...1).map { z in ColumnAddress(x: address.x + x, z: address.z + z) } }
            }
        }
        for address in owners where visited.insert(address).inserted {
            try Task.checkCancellation()
            do {
                if let column = try await read(address) { columns[address] = column }
            } catch WorldError.notGenerated { ownerFailure = .notGenerated }
        }
        let candidates = columns.keys.sorted().flatMap { columns[$0]!.entities } + additionalEntities
        if let intersection = try await entityIntersection(in: candidates, limit: traced.distance),
            traced.failure == nil || intersection.distance < traced.distance
        {
            return (.entity(intersection.entity), nil, intersection.shape, intersection.distance)
        }
        if let failure = traced.failure ?? ownerFailure { throw failure }
        return traced.hit.map { (.block($0), columns[$0.position.column], nil, traced.distance) }
    }

    package func distance(to lower: SIMD3<Double>, _ upper: SIMD3<Double>) -> Double? {
        guard (0..<3).allSatisfy({ origin[$0].isFinite && direction[$0].isFinite && lower[$0].isFinite && upper[$0].isFinite }),
            simd_length_squared(direction).isFinite, simd_length_squared(direction) > 0
        else { return nil }
        return boxIntersection(lower: lower, upper: upper, along: simd_normalize(direction)).map { max(0, $0.near) }
    }

    func boxIntersection(lower: SIMD3<Double>, upper: SIMD3<Double>, along d: SIMD3<Double>) -> (near: Double, far: Double, normal: SIMD3<Int>)? {
        var near = -Double.infinity
        var far = Double.infinity
        var normal = SIMD3<Int>.zero
        for axis in 0..<3 {
            if d[axis] == 0 {
                guard origin[axis] >= lower[axis], origin[axis] <= upper[axis] else { return nil }
                continue
            }
            let a = (lower[axis] - origin[axis]) / d[axis]
            let b = (upper[axis] - origin[axis]) / d[axis]
            if min(a, b) > near {
                near = min(a, b)
                normal = .zero
                normal[axis] = d[axis] > 0 ? -1 : 1
            }
            far = min(far, max(a, b))
        }
        guard far >= max(0, near) else { return nil }
        return (near, far, normal)
    }

    private final class Trace: Sendable {
        let hit: Hit?
        let columns: [ColumnAddress: ChunkColumn]
        let distance: Double
        let failure: (any Error)?
        init(_ hit: Hit?, _ columns: [ColumnAddress: ChunkColumn], _ distance: Double, failure: (any Error)? = nil) {
            self.hit = hit
            self.columns = columns
            self.distance = distance
            self.failure = failure
        }
    }

    private func trace(read: @Sendable (ColumnAddress) async throws -> ChunkColumn?, stopAtUnknown: Bool = false) async throws -> Trace {
        let lengthSquared = simd_length_squared(direction)
        guard origin.x.isFinite, origin.y.isFinite, origin.z.isFinite, direction.x.isFinite, direction.y.isFinite, direction.z.isFinite,
            lengthSquared.isFinite, lengthSquared > 0, maximumDistance.isFinite, maximumDistance > 0, maximumDistance <= 4096,
            abs(origin.x) < WorldLimits.serializedMagnitudeExclusive, abs(origin.z) < WorldLimits.serializedMagnitudeExclusive, abs(origin.y) < 2048
        else { return Trace(nil, [:], 0) }
        guard var traversal = VoxelRayTraversal(origin: origin, direction: direction, maximumDistance: maximumDistance) else { return Trace(nil, [:], 0) }
        var fluid: Hit?
        var leavingSolid = false
        var opaqueVolumes: [BlockState: Bool] = [:]
        var enteredBounds = false
        var columns: [ColumnAddress: ChunkColumn] = [:]
        while let cell = traversal.next() {
            try Task.checkCancellation()
            let p = cell.position
            let entered = cell.distance
            let inside = bounds?.contains(p) ?? true
            if !inside, enteredBounds { return Trace(fluid, columns, entered) }
            if inside { enteredBounds = true }
            if inside, columns[p.column] == nil {
                do {
                    guard let column = try await read(p.column) else {
                        if stopAtUnknown {
                            return Trace(fluid, columns, entered, failure: fluid == nil ? UnavailableColumn(column: p.column) : nil)
                        }
                        if stopsAtUnavailable { return Trace(fluid, columns, entered) }
                        throw UnavailableColumn(column: p.column)
                    }
                    columns[p.column] = column
                } catch WorldError.notGenerated {
                    guard stopAtUnknown else { throw WorldError.notGenerated }
                    return Trace(fluid, columns, entered, failure: WorldError.notGenerated)
                }
            }
            if inside, let page = columns[p.column]?.sections[p.section], visible?(p) ?? true {
                let state = page.palette[Int(page.indices[p.index])]
                var solid = !state.isAir && !state.isOmitted && !FluidKind.isPure(state)
                if solid, skipsContainingSolid, entered == 0 || leavingSolid, let isOpaqueVolume {
                    if let known = opaqueVolumes[state] {
                        solid = known
                    } else {
                        solid = isOpaqueVolume(state)
                        opaqueVolumes[state] = solid
                    }
                }
                if entered == 0, skipsContainingSolid { leavingSolid = solid }
                if !solid { leavingSolid = false }
                if !state.isAir && !state.isOmitted {
                    let hit = Hit(position: p, normal: cell.normal)
                    if !includesFluids && FluidKind.isPure(state) {
                        if fluid == nil { fluid = hit }
                    } else if !leavingSolid {
                        return Trace(hit, columns, entered)
                    }
                }
            } else {
                leavingSolid = false
            }
        }
        return Trace(fluid, columns, maximumDistance)
    }
    package init(
        origin: SIMD3<Double>, direction: SIMD3<Double>, terrain: Bool = false, terrainGuide: ResourceGuide? = nil, includesFluids: Bool = false,
        entityShape: (@Sendable (WorldEntity) async throws -> EntityShape?)? = nil, visible: (@Sendable (BlockPosition) -> Bool)? = nil,
        additionalEntities: [WorldEntity] = [], bounds: BlockSelection? = nil
    ) {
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
