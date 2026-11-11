import Foundation
import WorldModel
import simd

package enum EntityLook {
    package static func direction(yaw: Double, pitch: Double) -> SIMD3<Double> {
        let y = yaw * Double.pi / 180
        let p = pitch * Double.pi / 180
        return SIMD3(-sin(y) * cos(p), -sin(p), cos(y) * cos(p))
    }
    package static func angles(from origin: SIMD3<Double>, to point: SIMD3<Double>, yaw: Double) -> SIMD2<Double>? {
        let delta = point - origin
        let length = simd_length(delta)
        guard length.isFinite, length > 0.05 else { return nil }
        let horizontal = hypot(delta.x, delta.z)
        return SIMD2(horizontal > 0.0001 ? atan2(-delta.x, delta.z) * 180 / Double.pi : yaw, atan2(-delta.y, horizontal) * 180 / Double.pi)
    }

    package static func aim(from body: SIMD3<Double>, head: SIMD3<Double>, to point: SIMD3<Double>, yaw: Double) -> SIMD2<Double>? {
        let delta = point - body
        let radius = hypot(delta.x, delta.z)
        let angle = yaw * Double.pi / 180
        let offset = head - body
        let lateral = offset.x * cos(angle) + offset.z * sin(angle)
        guard radius.isFinite else { return nil }
        if radius <= abs(lateral) + 0.0001 {
            let forward = simd_dot(offset, direction(yaw: yaw, pitch: 0))
            guard radius < 0.0001, abs(lateral) < 0.0001, forward <= 0 else { return nil }
            return angles(from: head, to: point, yaw: yaw)
        }
        let next = atan2(-delta.x, delta.z) + asin(lateral / radius)
        let turn = next - angle
        let c = cos(turn)
        let s = sin(turn)
        let origin = body + SIMD3(c * offset.x - s * offset.z, offset.y, s * offset.x + c * offset.z)
        guard simd_dot(point - origin, direction(yaw: next * 180 / Double.pi, pitch: 0)) >= 0 else { return nil }
        guard let pitch = angles(from: origin, to: point, yaw: next * 180 / Double.pi)?.y else { return nil }
        return SIMD2(atan2(sin(next), cos(next)) * 180 / Double.pi, pitch)
    }

}
