import Foundation
import simd

package struct EntityBillboard: Hashable, Sendable {
    package struct Orientation: Codable, Hashable, Sendable {
        package enum Mode: String, Codable, Sendable { case fixed, vertical, horizontal, center }

        package let mode: Mode
        package let yaw: Float
        package let pitch: Float

        package init(mode: Mode, yaw: Float, pitch: Float) {
            self.mode = mode
            self.yaw = yaw
            self.pitch = pitch
        }

        package var valid: Bool { yaw.isFinite && pitch.isFinite && abs(yaw) <= 1_048_576 && abs(pitch) <= 1_048_576 }

        package func rotation(toward forward: SIMD3<Float>? = nil, parentYaw: Float = 0) -> simd_quatf {
            var yaw = -self.yaw * .pi / 180
            var pitch = self.pitch * .pi / 180
            if let forward, simd_length_squared(forward) > 0, (0..<3).allSatisfy({ forward[$0].isFinite }) {
                let look = simd_normalize(forward)
                if mode == .vertical || mode == .center { yaw = .pi - atan2(-look.x, look.z) - parentYaw }
                if mode == .horizontal || mode == .center { pitch = asin(min(1, max(-1, look.y))) }
            }
            return simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
        }
    }

    package let orientation: Orientation
    package let placement: EntityPartTransform
    private let inversePlacement: EntityPartTransform

    package init(orientation: Orientation, placement: simd_float4x4 = matrix_identity_float4x4) {
        self.orientation = orientation
        self.placement = EntityPartTransform(placement)
        inversePlacement = EntityPartTransform(placement.inverse)
    }

    package var valid: Bool { orientation.valid && placement.valid && inversePlacement.valid }

    package func translated(_ offset: SIMD3<Float>) -> Self {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(offset, 1)
        return Self(orientation: orientation, placement: transform * placement.matrix)
    }

    package func transform(toward forward: SIMD3<Float>, parentYaw: Float = 0) -> EntityPartTransform {
        let fixed = orientation.rotation()
        let facing = orientation.rotation(toward: forward, parentYaw: parentYaw)
        return EntityPartTransform(placement.matrix * simd_float4x4(facing * fixed.inverse) * inversePlacement.matrix)
    }
}
