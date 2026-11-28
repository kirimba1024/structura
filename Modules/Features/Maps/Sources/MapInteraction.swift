import Foundation
import MapsCore
import Meshing

package enum MapScrollMotion: Sendable {
    case pan(SIMD2<Double>)
    case zoom(Double)
}

package enum MapInteraction {
    package static let dragThreshold: CGFloat = 4

    package static func isClick(from start: CGPoint, to end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) < dragThreshold
    }

    package static func boundedSpan(_ span: Double, extent: Double, mini: Bool = false) -> Double {
        let minimum = mini ? 16.0 : MapViewRegion.minimumSpan
        let maximum = max(minimum, extent)
        return span.isFinite ? min(maximum, max(minimum, span)) : maximum
    }

    package static func scroll(_ delta: SIMD2<Double>, precise: Bool, zoom: Bool, momentum: Bool = false) -> MapScrollMotion? {
        guard delta.x.isFinite, delta.y.isFinite, delta != .zero else { return nil }
        if precise, !zoom { return .pan(delta) }
        guard delta.y != 0, !momentum else { return nil }
        let exponent = min(2, max(-2, delta.y * (precise ? 0.01 : 0.12)))
        return .zoom(exp(exponent))
    }

    package static func magnify(_ delta: Double) -> MapScrollMotion? {
        let scale = 1 + delta
        guard delta.isFinite, delta != 0, scale > 0 else { return nil }
        return .zoom(scale)
    }

    package static func cameraDirection(_ forward: SIMD3<Float>, projection: OrthographicProjection) -> SIMD2<Double> {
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
