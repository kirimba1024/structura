import Foundation
import Meshing
import simd

package struct IsometricMapRegion: Equatable, Sendable {
    package let center: SIMD3<Double>
    package let span: Double
    package var turn = 0
    package var aspect = 1.0

    package var forward: SIMD3<Double> {
        let yaw = Double(turn) * Double.pi / 2 + Double.pi / 4
        let pitch = Double.pi / 3
        return SIMD3(-sin(yaw) * cos(pitch), -sin(pitch), -cos(yaw) * cos(pitch))
    }
    package var right: SIMD3<Double> { simd_normalize(simd_cross(forward, SIMD3(0, 1, 0))) }
    package var up: SIMD3<Double> { simd_cross(right, forward) }
    package var eye: SIMD3<Double> { center - forward * 1024 }

    package func coordinates(_ point: SIMD3<Double>) -> SIMD2<Double> {
        let relative = point - center
        return SIMD2(0.5 + simd_dot(relative, right) / span, 0.5 - simd_dot(relative, up) * aspect / span)
    }

    package func position(_ unit: SIMD2<Double>) -> SIMD3<Double> {
        let horizontal = right * (unit.x - 0.5) * span
        let groundUp = SIMD3(up.x, 0, up.z) / simd_length_squared(SIMD3(up.x, 0, up.z))
        return center + horizontal + groundUp * (0.5 - unit.y) * span / aspect
    }

    package func panned(_ fraction: SIMD2<Double>) -> SIMD3<Double> { position(SIMD2(repeating: 0.5) - fraction) }

    package func zoomed(by factor: Double, at anchor: SIMD2<Double>) -> Self {
        guard factor.isFinite, factor > 0 else { return self }
        let next = max(MapViewRegion.minimumSpan, span / factor)
        guard next.isFinite, next != span else { return self }
        var result = Self(center: center, span: next, turn: turn, aspect: aspect)
        result = Self(center: center + position(anchor) - result.position(anchor), span: next, turn: turn, aspect: aspect)
        guard result.center.x.isFinite, result.center.y.isFinite, result.center.z.isFinite else { return self }
        return result
    }
    package init(center: SIMD3<Double>, span: Double, turn: Int = 0, aspect: Double = 1.0) {
        self.center = center
        self.span = span
        self.turn = turn
        self.aspect = aspect
    }
}
