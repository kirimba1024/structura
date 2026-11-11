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
            projection: projection, mode: mode, plane: plane)
    }

    package func resolve(_ column: ChunkColumn) throws -> BlockPosition? {
        let result = try MapProjectionRaster.build(
            geometry, columns: [column.address: column], materials: MaterialLibrary(textures: [], layers: [:]))
        guard let depth = result.depths.first, depth >= 0, result.known?.first == 255 else { return nil }
        return geometry.position(x: 0, y: 0, depth: Int(depth))
    }
}
