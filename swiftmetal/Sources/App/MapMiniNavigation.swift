import Foundation
import simd

extension MapSession {
    func miniRegion(at position: SIMD3<Double>,projection: MapProjection,size: CGSize,frame: MapFrame? = nil) -> MapViewRegion {
        let aspect = Double(size.height/max(1,size.width))
        let plane = crossSections.first { $0.projection == projection }
        let initial = projection == .top && isStructureMap ? frame?.region : nil
        let span = miniSpans[projection] ?? initial?.span ?? plane?.span ?? 192
        if let center = miniCenters[projection] {
            return MapViewRegion(center: center,span: span,projection: projection,verticalSpan: span*aspect)
        }
        if projection.depthAxis != 1 {
            return MapPlaneSession.region(at: position,height: mapHeightRange,projection: projection,
                readyBounds: frame?.geometry?.bounds,occupiedHeight: frame?.occupiedHeight(around: position,span: span),span: span,aspect: aspect)
        }
        return MapViewRegion(center: initial?.center ?? position,span: span,projection: projection,verticalSpan: span*aspect)
    }

    func navigateMini(_ motion: MapScrollMotion,at position: SIMD3<Double>,projection: MapProjection,size: CGSize,anchor: SIMD2<Double>,frame: MapFrame?) {
        let region = miniRegion(at: position,projection: projection,size: size,frame: frame)
        switch motion {
        case .pan(let pixels):
            guard pixels.x.isFinite,pixels.y.isFinite else { return }
            miniCenters[projection] = simd_clamp(region.panned(SIMD2(pixels.x/size.width,pixels.y/size.height)),
                SIMD3(repeating: -30_000_000),SIMD3(repeating: 30_000_000))
        case .zoom(let scale):
            guard scale.isFinite,scale > 0 else { return }
            let factor = region.span/max(16,min(maximumSpan,region.span/scale))
            let next = region.zoomed(by: factor,at: anchor,maximumSpan: maximumSpan)
            miniSpans[projection] = next.span
            miniCenters[projection] = next.center
        }
    }
}
