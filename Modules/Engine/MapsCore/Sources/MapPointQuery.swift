import Assets
import Foundation
import Meshing
import WorldModel

package struct MapPointQuery: Sendable {
    package let geometry: MapGeometry

    package init(point: BlockPosition, projection: OrthographicProjection, mode: MapMode, plane: Int, height: WorldHeight) {
        var low = SIMD3(point.x, point.y, point.z)
        var high = low
        let axis = projection.depthAxis
        if mode == .slice {
            low[axis] = plane
            high[axis] = plane
        } else if axis == 1 {
            low.y = height.minimum
            high.y = height.maximum - 1
        } else {
            low[axis] = floorDiv(low[axis], 16) * 16
            high[axis] = low[axis] + 15
        }
        geometry = MapGeometry(
            bounds: BlockSelection(
                BlockPosition(x: low.x, y: low.y, z: low.z), BlockPosition(x: high.x, y: high.y, z: high.z)),
            projection: projection, mode: mode, plane: plane, startsAtPlane: mode == .projection && axis == 1)
    }

    package init?(point: BlockPosition, frame: MapGeometry) {
        let projection = frame.projection
        let position = SIMD3(point.x, point.y, point.z)
        guard [projection.horizontalAxis, projection.verticalAxis].allSatisfy({ (frame.low[$0]...frame.high[$0]).contains(position[$0]) }) else {
            return nil
        }
        var low = position
        var high = position
        low[projection.depthAxis] = frame.low[projection.depthAxis]
        high[projection.depthAxis] = frame.high[projection.depthAxis]
        geometry = MapGeometry(
            bounds: BlockSelection(
                BlockPosition(x: low.x, y: low.y, z: low.z), BlockPosition(x: high.x, y: high.y, z: high.z)),
            projection: projection, mode: frame.mode, plane: frame.plane, startsAtPlane: frame.startsAtPlane)
    }

    private init(geometry: MapGeometry) { self.geometry = geometry }

    package var segments: [Self] {
        let projection = geometry.projection
        let axis = projection.depthAxis
        guard geometry.mode == .projection, axis != 1 else { return [self] }
        guard let bounds = geometry.depthBounds else { return [] }
        let columns = bounds.columns
        let ordered = projection.reverseDepth ? Array(columns.reversed()) : columns
        let lower = SIMD3(bounds.lower.x, bounds.lower.y, bounds.lower.z)
        let upper = SIMD3(bounds.upper.x, bounds.upper.y, bounds.upper.z)
        return ordered.map { column in
            let first = (axis == 0 ? column.x : column.z) * 16
            var low = lower
            var high = upper
            low[axis] = max(low[axis], first)
            high[axis] = min(high[axis], first + 15)
            let segment = BlockSelection(
                BlockPosition(x: low.x, y: low.y, z: low.z), BlockPosition(x: high.x, y: high.y, z: high.z))
            return Self(geometry: MapGeometry(bounds: segment, projection: projection, mode: .projection, plane: geometry.plane))
        }
    }

    package func sample(_ column: ChunkColumn) throws -> (known: Bool, point: BlockPosition?) {
        let result = try MapProjectionRaster.build(
            geometry, columns: [column.address: column], materials: MaterialLibrary(textures: [], layers: [:]))
        guard result.known?.first == 255 else { return (false, nil) }
        guard let depth = result.depths.first, depth >= 0 else { return (true, nil) }
        return (true, geometry.position(x: 0, y: 0, depth: Int(depth)))
    }

    package func resolve(_ column: ChunkColumn) throws -> BlockPosition? { try sample(column).point }
}
