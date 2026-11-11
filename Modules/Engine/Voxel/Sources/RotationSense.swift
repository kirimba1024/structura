import WorldModel
import simd

package enum RotationSense {
    package static func handedness(_ axis: BlockAxis) -> Double {
        var normal = SIMD3<Int>.zero
        var point = SIMD3<Int>.zero
        normal[axis.index] = 1
        point[(axis.index + 1) % 3] = 1
        let rotated = BlockTransform(axis: axis, mirror: false).vector(point)
        return simd_dot(SIMD3<Double>(normal), simd_cross(SIMD3<Double>(point), SIMD3<Double>(rotated)))
    }

    package static func counterclockwise(_ axis: BlockAxis, toward: SIMD3<Double>, previous: Int = 1) -> Int {
        let length = simd_length(toward)
        guard length.isFinite, length > 0 else { return previous }
        let facing = toward[axis.index] / length * handedness(axis)
        return abs(facing) < 0.15 ? previous : facing > 0 ? 1 : -1
    }

    package static func radians(_ degrees: Double, around axis: BlockAxis) -> Double {
        degrees * handedness(axis) * Double.pi / 180
    }
}
