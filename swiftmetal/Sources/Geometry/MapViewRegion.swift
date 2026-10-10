import Foundation

struct MapViewRegion: Equatable, Sendable {
    let center: SIMD3<Double>
    let span: Double
    let projection: MapProjection
    var verticalSpan: Double? = nil

    var height: Double { verticalSpan ?? span }

    func coordinates(_ point: SIMD3<Double>) -> SIMD2<Double> {
        let h = projection.horizontalAxis,v = projection.verticalAxis
        return SIMD2(0.5+(point[h]-center[h])/span*(projection.reverseHorizontal ? -1 : 1),
                     0.5+(point[v]-center[v])/height*(projection.reverseVertical ? -1 : 1))
    }

    func position(_ unit: SIMD2<Double>) -> SIMD3<Double> {
        var point = center
        point[projection.horizontalAxis] += (unit.x-0.5)*span*(projection.reverseHorizontal ? -1 : 1)
        point[projection.verticalAxis] += (unit.y-0.5)*height*(projection.reverseVertical ? -1 : 1)
        return point
    }

    func panned(_ fraction: SIMD2<Double>) -> SIMD3<Double> {
        position(SIMD2(0.5,0.5)-fraction)
    }

    func zoomed(by scale: Double,at anchor: SIMD2<Double>,minimumSpan: Double = 4) -> Self {
        guard scale.isFinite,scale > 0 else { return self }
        let next = max(minimumSpan,span/scale),point = position(anchor)
        guard next.isFinite else { return self }
        let vertical = verticalSpan.map { $0*next/span }
        var region = Self(center: center,span: next,projection: projection,verticalSpan: vertical)
        region = Self(center: center+point-region.position(anchor),span: next,projection: projection,verticalSpan: vertical)
        guard region.center.x.isFinite,region.center.y.isFinite,region.center.z.isFinite,region.height.isFinite else { return self }
        return region
    }
}
