import Foundation
import Meshing
import Voxel

package struct MapViewRegion: Equatable, Sendable {
    package static let minimumSpan = 4.0
    package let center: SIMD3<Double>
    package let span: Double
    package let projection: OrthographicProjection
    package var verticalSpan: Double? = nil

    package var height: Double { verticalSpan ?? span }

    package func coordinates(_ point: SIMD3<Double>) -> SIMD2<Double> {
        let h = projection.horizontalAxis
        let v = projection.verticalAxis
        return SIMD2(
            0.5 + (point[h] - center[h]) / span * (projection.reverseHorizontal ? -1 : 1),
            0.5 + (point[v] - center[v]) / height * (projection.reverseVertical ? -1 : 1))
    }

    package func position(_ unit: SIMD2<Double>) -> SIMD3<Double> {
        var point = center
        point[projection.horizontalAxis] += (unit.x - 0.5) * span * (projection.reverseHorizontal ? -1 : 1)
        point[projection.verticalAxis] += (unit.y - 0.5) * height * (projection.reverseVertical ? -1 : 1)
        return point
    }

    package func panned(_ fraction: SIMD2<Double>) -> SIMD3<Double> {
        position(SIMD2(0.5, 0.5) - fraction)
    }

    package func zoomed(by scale: Double, at anchor: SIMD2<Double>, minimumSpan: Double = MapViewRegion.minimumSpan) -> Self {
        guard scale.isFinite, scale > 0 else { return self }
        let next = max(minimumSpan, span / scale)
        let point = position(anchor)
        guard next.isFinite, next != span else { return self }
        let vertical = verticalSpan.map { $0 * next / span }
        var region = Self(center: center, span: next, projection: projection, verticalSpan: vertical)
        region = Self(center: center + point - region.position(anchor), span: next, projection: projection, verticalSpan: vertical)
        guard region.center.x.isFinite, region.center.y.isFinite, region.center.z.isFinite, region.height.isFinite else { return self }
        return region
    }
    package init(center: SIMD3<Double>, span: Double, projection: OrthographicProjection, verticalSpan: Double? = nil) {
        self.center = center
        self.span = span
        self.projection = projection
        self.verticalSpan = verticalSpan
    }
}
