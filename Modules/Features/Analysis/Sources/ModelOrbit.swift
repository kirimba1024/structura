import Foundation
import simd

package struct ModelOrbit: Equatable, Sendable {
    package static let initialElevation = 29.0
    package var azimuth = 35.0
    package var elevation = 29.0
    package private(set) var scale = 1.0

    package mutating func zoom(_ delta: Double) {
        guard delta.isFinite else { return }
        scale = min(16, max(0.25, scale * exp(min(4, max(-4, delta * 0.01)))))
    }

    package mutating func magnify(_ amount: Double) {
        guard amount.isFinite, amount > -1 else { return }
        scale = min(16, max(0.25, scale * (1 + amount)))
    }

    package mutating func advance(_ seconds: Double) { azimuth = (azimuth + 30 * min(0.05, max(0, seconds))).truncatingRemainder(dividingBy: 360) }

    package mutating func drag(dx: Double, dy: Double) {
        azimuth = (azimuth - dx * 0.5).truncatingRemainder(dividingBy: 360)
        elevation = min(80, max(-80, elevation + dy * 0.5))
    }

    package func eye(center: SIMD3<Float>, radius: Float, aspect: Float, projectionTangent: Float) -> SIMD3<Float> {
        let a = azimuth * .pi / 180
        let e = elevation * .pi / 180
        let distance = max(0.25, radius / projectionTangent / min(1, max(0.1, aspect)) * 1.15) / Float(scale)
        return center + SIMD3(Float(sin(a) * cos(e)), Float(sin(e)), Float(cos(a) * cos(e))) * distance
    }

    package func eye(center: SIMD3<Float>, halfExtent: SIMD3<Float>, aspect: Float, projectionTangent: Float) -> SIMD3<Float> {
        let a = Float(azimuth * .pi / 180)
        let e = Float(elevation * .pi / 180)
        let direction = SIMD3(sin(a) * cos(e), sin(e), cos(a) * cos(e))
        let vertical = max(0.01, projectionTangent)
        let horizontal = vertical * max(0.05, aspect)
        let fit = Float(Self.initialElevation * .pi / 180)
        let c = cos(fit)
        let s = sin(fit)
        let radius = sqrt(halfExtent.x * halfExtent.x + halfExtent.z * halfExtent.z)
        let height = halfExtent.y
        let horizontalLimit = radius * sqrt(c * c + pow(1.08 / horizontal, 2)) + height * abs(s)
        let k = 1.08 / vertical
        let verticalLimit = max(radius * abs(c - k * s) + height * abs(s + k * c), radius * abs(c + k * s) + height * abs(s - k * c))
        let distance = max(0.05, horizontalLimit, verticalLimit)
        return center + direction * distance / Float(scale)
    }
    package init(azimuth: Double = 35.0, elevation: Double = ModelOrbit.initialElevation) {
        self.azimuth = azimuth
        self.elevation = elevation
    }
}
