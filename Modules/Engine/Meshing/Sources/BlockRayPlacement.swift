import Foundation
import Voxel
import WorldModel
import simd

extension BlockRay {
    package func planePoint(y: Int, inside bounds: BlockSelection) -> BlockPosition? {
        guard origin.x.isFinite, origin.y.isFinite, origin.z.isFinite, direction.x.isFinite, direction.y.isFinite, direction.z.isFinite,
            abs(direction.y) > 1e-12
        else { return nil }
        let distance = (Double(y) - origin.y) / direction.y
        guard distance >= 0, distance * simd_length(direction) <= maximumDistance else { return nil }
        let value = origin + direction * distance
        guard value.x >= Double(bounds.lower.x), value.x < Double(bounds.upper.x) + 1,
            value.z >= Double(bounds.lower.z), value.z < Double(bounds.upper.z) + 1
        else { return nil }
        let point = BlockPosition(x: Int(floor(value.x)), y: y, z: Int(floor(value.z)))
        return bounds.contains(point) ? point : nil
    }

    package func planeHit(y: Int, inside bounds: BlockSelection) -> Hit? {
        planePoint(y: y, inside: bounds).map { Hit(position: $0 + SIMD3(0, -1, 0), normal: SIMD3(0, 1, 0)) }
    }

    package func brushPoint(placing: Bool, planeY: Int?, inside bounds: BlockSelection?, read: @Sendable (ColumnAddress) async throws -> ChunkColumn?)
        async throws -> BlockPosition?
    {
        try await brushHit(placing: placing, planeY: planeY, inside: bounds, read: read)?.position
    }

    package func brushHit(placing: Bool, planeY: Int?, inside bounds: BlockSelection?, read: @Sendable (ColumnAddress) async throws -> ChunkColumn?)
        async throws -> Hit?
    {
        try await brushHitWithColumn(placing: placing, planeY: planeY, inside: bounds, read: read)?.hit
    }

    package func brushHitWithColumn(
        placing: Bool, planeY: Int?, inside bounds: BlockSelection?, read: @Sendable (ColumnAddress) async throws -> ChunkColumn?
    ) async throws -> (hit: Hit, column: ChunkColumn?)? {
        var ray = self
        if let bounds {
            ray.bounds = bounds
            ray.stopsAtUnavailable = true
        }
        if let result = try await ray.hitWithColumn(read: read) {
            let hit = result.hit
            let replaces: Bool
            if placing, let column = result.column {
                let p = hit.position
                let state = column.sections[p.section]?.state(p.x & 15, p.y & 15, p.z & 15) ?? .air
                replaces = try SurfacePlacement.canReplace(state, with: placementNames)
            } else {
                replaces = false
            }
            let target = Hit(
                position: placing && !replaces ? hit.position + hit.normal : hit.position, normal: hit.normal,
                placement: placementSurface(normal: hit.normal, upper: surfacePoint(hit).y - Double(hit.position.y) > 0.5))
            return (target, target.position.column == hit.position.column ? result.column : nil)
        }
        guard let bounds, let point = planePoint(y: planeY ?? bounds.lower.y, inside: bounds) else { return nil }
        guard let column = try await read(point.column) else { throw UnavailableColumn(column: point.column) }
        return (Hit(position: point, normal: SIMD3(0, 1, 0), placement: placementSurface(normal: SIMD3(0, 1, 0), upper: false)), column)
    }

    private func placementSurface(normal: SIMD3<Int>, upper: Bool) -> SurfacePlacement.Surface? {
        guard let face = BlockDirection.allCases.first(where: { $0.vector == normal }) else { return nil }
        return SurfacePlacement.Surface(normal: face, upper: upper, look: placementLook ?? direction)
    }

    package func surfacePoint(_ hit: Hit) -> SIMD3<Double> {
        let axis = hit.normal.x != 0 ? 0 : hit.normal.y != 0 ? 1 : 2
        let plane = hit.position.vector[axis] + (hit.normal[axis] > 0 ? 1 : 0)
        guard abs(direction[axis]) > 1e-12 else { return hit.position.vector + 0.5 }
        return origin + direction * ((plane - origin[axis]) / direction[axis])
    }

}
