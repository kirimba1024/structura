import Foundation
import MapsCore
import Meshing

package enum MapScrollMotion: Sendable {
    case pan(SIMD2<Double>)
    case zoom(Double)
}

package enum MapInteraction {
    package static func boundedSpan(_ span: Double, frame: MapFrame?, mini: Bool = false) -> Double {
        var source = LocalMapGeometry.span
        if let frame, frame.width > 0, frame.height > 0 {
            let region = frame.region
            var coverage = CGRect.null
            for rect in frame.coverage where rect.width > 0 && rect.height > 0 {
                coverage = coverage.union(CGRect(x: Double(rect.x), y: Double(rect.y), width: Double(rect.width), height: Double(rect.height)))
            }
            source =
                coverage.isNull
                ? max(region.span, region.height)
                : max(Double(coverage.width) / Double(frame.width) * region.span, Double(coverage.height) / Double(frame.height) * region.height)
        }
        let minimum = mini ? 16.0 : 4.0
        let maximum = max(minimum, source * (mini ? 4 : 8))
        return span.isFinite ? min(maximum, max(minimum, span)) : maximum
    }

    package static func scroll(_ delta: SIMD2<Double>, precise: Bool, zoom: Bool) -> MapScrollMotion? {
        guard delta.x.isFinite, delta.y.isFinite, delta != .zero else { return nil }
        if precise, !zoom { return .pan(delta) }
        guard delta.y != 0 else { return nil }
        let exponent = min(2, max(-2, delta.y * (precise ? 0.01 : 0.12)))
        return .zoom(exp(exponent))
    }

    package static func cameraDirection(_ forward: SIMD3<Float>, projection: MapProjection) -> SIMD2<Double> {
        SIMD2(
            Double(forward[projection.horizontalAxis]) * (projection.reverseHorizontal ? -1 : 1),
            Double(forward[projection.verticalAxis]) * (projection.reverseVertical ? -1 : 1))
    }

    package static func radius(_ current: Double, magnification: Double) -> Double? {
        guard magnification.isFinite, magnification > 0 else { return nil }
        let next = (current + 0.5) / magnification - 0.5
        return next.isFinite ? max(-0.375, next) : nil
    }

    package static func valid(point: CGPoint, size: CGSize) -> Bool {
        point.x.isFinite && point.y.isFinite && size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    package static func contains(_ point: CGPoint, size: CGSize) -> Bool {
        valid(point: point, size: size) && point.x >= 0 && point.y >= 0 && point.x < size.width && point.y < size.height
    }

}
