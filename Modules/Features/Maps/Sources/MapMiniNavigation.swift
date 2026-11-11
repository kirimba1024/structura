import Foundation
import MapsCore
import Meshing
import Minecraft
import simd

extension MapSession {
    package func miniSpan(_ projection: OrthographicProjection, frame: MapFrame? = nil) -> Double {
        let initial = projection == .top && isStructureMap ? frame?.region.span : nil
        return boundedSpan(miniSpans[projection] ?? initial ?? 192, projection: projection, mini: true)
    }

    package func miniRegion(at position: SIMD3<Double>, projection: OrthographicProjection, size: CGSize, frame: MapFrame? = nil) -> MapViewRegion {
        let aspect = Double(size.height / max(1, size.width))
        let span = miniSpan(projection, frame: frame)
        if let center = miniCenters[projection] {
            return MapViewRegion(center: center, span: span, projection: projection, verticalSpan: span * aspect)
        }
        if let offset = miniFollowOffsets[projection] {
            return MapViewRegion(center: position + offset, span: span, projection: projection, verticalSpan: span * aspect)
        }
        if projection.depthAxis != 1 {
            return MapPlaneSession.region(
                at: position, height: mapHeightRange, projection: projection,
                readyBounds: frame?.geometry?.bounds, occupiedHeight: frame?.occupiedHeight(around: position, span: span), span: span, aspect: aspect)
        }
        let initial = projection == .top && isStructureMap ? frame?.region : nil
        return MapViewRegion(center: initial?.center ?? position, span: span, projection: projection, verticalSpan: span * aspect)
    }

    package func zoomedMiniRegion(
        at position: SIMD3<Double>, projection: OrthographicProjection, size: CGSize, by scale: Double, at anchor: SIMD2<Double>, frame: MapFrame?
    ) -> MapViewRegion {
        let region = miniRegion(at: position, projection: projection, size: size, frame: frame)
        guard scale.isFinite, scale > 0, scale != 1 else { return region }
        return region.zoomed(by: region.span / boundedSpan(region.span / scale, projection: projection, mini: true), at: anchor, minimumSpan: 16)
    }

    package func navigateMini(
        _ motion: MapScrollMotion, at position: SIMD3<Double>, projection: OrthographicProjection, size: CGSize, anchor: SIMD2<Double>, frame: MapFrame?
    ) {
        guard MapInteraction.valid(point: CGPoint(x: anchor.x, y: anchor.y), size: size),
            (0...1).contains(anchor.x), (0...1).contains(anchor.y)
        else { return }
        switch motion {
        case .pan(let pixels):
            guard pixels.x.isFinite, pixels.y.isFinite, pixels != .zero else { return }
            let region = miniRegion(at: position, projection: projection, size: size, frame: frame)
            miniCenters[projection] = simd_clamp(
                region.panned(SIMD2(pixels.x / size.width, pixels.y / size.height)),
                SIMD3(repeating: Double(WorldLimits.horizontal.lowerBound)), SIMD3(repeating: Double(WorldLimits.horizontal.upperBound)))
        case .zoom(let scale):
            guard scale.isFinite, scale > 0, scale != 1 else { return }
            let next = zoomedMiniRegion(at: position, projection: projection, size: size, by: scale, at: anchor, frame: frame)
            guard next.span != miniSpan(projection, frame: frame) else { return }
            miniSpans[projection] = next.span
            miniCenters[projection] = next.center
        }
    }
}
