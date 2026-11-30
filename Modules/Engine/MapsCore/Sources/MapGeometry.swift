import Assets
import Foundation
import Meshing
import Voxel
import WorldModel

package struct MapGeometry: Equatable, Sendable {
    package let bounds: BlockSelection
    package let projection: OrthographicProjection
    package let mode: MapMode
    package let plane: Int
    package var step: Int = 1
    package var startsAtPlane = false

    package var width: Int { (bounds.dimensions[projection.horizontalAxis] + step - 1) / step }
    package var height: Int { (bounds.dimensions[projection.verticalAxis] + step - 1) / step }
    package var depth: Int { bounds.dimensions[projection.depthAxis] }
    package var rasterDependencies: BlockSelection {
        let sampled = depthBounds ?? bounds
        guard projection.depthAxis != 1 else { return sampled }
        return BlockSelection(sampled.lower, sampled.upper + SIMD3(0, 1, 0))
    }
    package var low: SIMD3<Int> { SIMD3(bounds.lower.x, bounds.lower.y, bounds.lower.z) }
    package var high: SIMD3<Int> { SIMD3(bounds.upper.x, bounds.upper.y, bounds.upper.z) }

    package var planeDepth: Int {
        let offset = plane - low[projection.depthAxis]
        return projection.reverseDepth ? depth - 1 - offset : offset
    }

    package var columns: [ColumnAddress] {
        if startsAtPlane, mode == .projection, projection.depthAxis != 1 {
            return depthBounds?.columns ?? []
        }
        guard mode == .slice, projection.depthAxis != 1 else { return bounds.columns }
        let axis = projection.depthAxis
        guard (low[axis]...high[axis]).contains(plane) else { return [] }
        return Array(Set((0..<width).map { x in position(x: x, y: 0, depth: planeDepth).column })).sorted()
    }

    var depthBounds: BlockSelection? {
        guard mode == .slice || mode == .projection && startsAtPlane else { return bounds }
        let range = depthRange(isCave: false)
        guard !range.isEmpty else { return nil }
        var lower = low
        var upper = high
        let axis = projection.depthAxis
        let a = position(x: 0, y: 0, depth: range.lowerBound).vector[axis]
        let b = position(x: 0, y: 0, depth: range.upperBound - 1).vector[axis]
        lower[axis] = min(Int(a), Int(b))
        upper[axis] = max(Int(a), Int(b))
        return BlockSelection(BlockPosition(x: lower.x, y: lower.y, z: lower.z), BlockPosition(x: upper.x, y: upper.y, z: upper.z))
    }

    package static func viewport(
        center: SIMD3<Double>, radius: Double, projection: OrthographicProjection, mode: MapMode,
        plane: Int?, worldHeight: WorldHeight, documentBounds: BlockSelection?, resolution: Int? = nil
    ) -> Self {
        let span = max(4, Int(((radius * 2 + 1) * 16).rounded()))
        var lower = SIMD3(
            Int(floor(center.x)) - span / 2,
            Int(floor(center.y)) - span / 2,
            Int(floor(center.z)) - span / 2
        )
        var upper = lower &+ SIMD3(repeating: span - 1)
        let axis = projection.depthAxis
        if let documentBounds {
            lower[axis] = SIMD3(documentBounds.lower.x, documentBounds.lower.y, documentBounds.lower.z)[axis]
            upper[axis] = SIMD3(documentBounds.upper.x, documentBounds.upper.y, documentBounds.upper.z)[axis]
        } else if mode != .surface && axis != 1 {
            lower[axis] = Int(floor(center[axis])) - TerrainRange.blocks
            upper[axis] = Int(floor(center[axis])) + TerrainRange.blocks - 1
        } else if axis == 1 {
            lower.y = worldHeight.minimum
            upper.y = worldHeight.maximum - 1
        }
        if axis != 1, mode == .slice || mode == .projection {
            lower.y = documentBounds?.lower.y ?? worldHeight.minimum
            upper.y = documentBounds?.upper.y ?? worldHeight.maximum - 1
        }
        let bounds = BlockSelection(
            BlockPosition(x: lower.x, y: lower.y, z: lower.z),
            BlockPosition(x: upper.x, y: upper.y, z: upper.z)
        )
        let target = resolution ?? (radius > 16 && mode != .surface ? 96 : mode == .slice && projection.depthAxis != 1 ? 512 : 192)
        return Self(
            bounds: bounds, projection: projection, mode: mode, plane: mode == .surface ? 0 : plane ?? Int(center[axis]),
            step: mode != .surface && span <= TerrainRange.blocks * 2 ? 1 : max(1, (span + max(1, target) - 1) / max(1, target)),
            startsAtPlane: mode == .projection && axis == 1
        )
    }

    package func depthRange(isCave: Bool) -> Range<Int> {
        if startsAtPlane, !(0..<depth).contains(planeDepth) { return 0..<0 }
        let start = mode == .slice || mode == .cutaway || isCave || startsAtPlane ? min(depth, max(0, planeDepth)) : 0
        let end = mode == .slice ? min(depth, max(0, planeDepth + 1)) : depth
        return start..<end
    }

    package func containsMarker(at point: BlockPosition) -> Bool {
        guard bounds.contains(point) else { return false }
        switch mode {
        case .surface, .projection: break
        case .slice: return depthRange(isCave: false).contains(coordinate(point).z)
        case .cutaway, .cave, .auto, .isometric:
            guard abs(Int(point.vector[projection.depthAxis]) - plane) <= 16 else { return false }
        }
        return !startsAtPlane || depthRange(isCave: false).contains(coordinate(point).z)
    }

    package func coordinate(_ point: BlockPosition) -> SIMD3<Int> {
        let offset = SIMD3(point.x, point.y, point.z) &- low
        let x = floorDiv(offset[projection.horizontalAxis], step)
        let y = floorDiv(offset[projection.verticalAxis], step)
        let z = offset[projection.depthAxis]
        return SIMD3(
            projection.reverseHorizontal ? width - 1 - x : x,
            projection.reverseVertical ? height - 1 - y : y,
            projection.reverseDepth ? depth - 1 - z : z
        )
    }

    package func position(x: Int, y: Int, depth: Int) -> BlockPosition {
        var point = low
        point[projection.horizontalAxis] += (projection.reverseHorizontal ? width - 1 - x : x) * step
        point[projection.verticalAxis] += (projection.reverseVertical ? height - 1 - y : y) * step
        point[projection.depthAxis] += projection.reverseDepth ? self.depth - 1 - depth : depth
        return BlockPosition(x: point.x, y: point.y, z: point.z)
    }
    package init(bounds: BlockSelection, projection: OrthographicProjection, mode: MapMode, plane: Int, step: Int = 1, startsAtPlane: Bool = false) {
        self.bounds = bounds
        self.projection = projection
        self.mode = mode
        self.plane = plane
        self.step = step
        self.startsAtPlane = startsAtPlane
    }
}
