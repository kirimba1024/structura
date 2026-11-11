import Voxel
import WorldModel
import simd

package struct CameraSnapshot: Sendable {
    package static let tangent = tan(70 * Float.pi / 360)
    package let position: SIMD3<Double>
    package let forward: SIMD3<Float>
    package let aspect: Float
    package let inputAt: Double?
    package let orthographicSpan: Float?
    package let right: SIMD3<Float>
    package let up: SIMD3<Float>
    private let planes: [SIMD3<Float>]
    private let horizontal: SIMD2<Float>

    package init(
        position: SIMD3<Double>, forward: SIMD3<Float>, aspect: Float, inputAt: Double?, orthographicSpan: Float? = nil,
        visibleHorizontal: SIMD2<Float> = SIMD2(-1, 1)
    ) {
        self.position = position
        self.forward = forward
        self.aspect = aspect
        self.inputAt = inputAt
        self.orthographicSpan = orthographicSpan
        horizontal = visibleHorizontal
        right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        up = simd_cross(right, forward)
        let tangent = Self.tangent
        planes = [
            right - forward * tangent * aspect * visibleHorizontal.x, forward * tangent * aspect * visibleHorizontal.y - right, forward * tangent + up,
            forward * tangent - up,
        ]
    }

    package func ray(x: Double, y: Double) -> BlockRay {
        if let span = orthographicSpan {
            let origin = position + SIMD3<Double>(right) * x * Double(span * aspect) / 2 + SIMD3<Double>(up) * y * Double(span) / 2
            return BlockRay(origin: origin, direction: SIMD3<Double>(forward))
        }
        let direction = forward + right * Float(x) * Self.tangent * aspect + up * Float(y) * Self.tangent
        return BlockRay(origin: position, direction: SIMD3<Double>(simd_normalize(direction)))
    }

    package func project(_ point: SIMD3<Double>) -> SIMD2<Float>? {
        let offset = SIMD3<Float>(point - position)
        let depth = simd_dot(offset, forward)
        guard depth > 0.05 else { return nil }
        if let span = orthographicSpan { return SIMD2(simd_dot(offset, right) * 2 / (span * aspect), simd_dot(offset, up) * 2 / span) }
        return SIMD2(simd_dot(offset, right) / (depth * Self.tangent * aspect), simd_dot(offset, up) / (depth * Self.tangent))
    }

    package func intersects(_ address: ColumnAddress, minimumY: Int, maximumY: Int, margin: Float = 0) -> Bool {
        let center = SIMD3<Float>(
            Float(Double(address.x * 16 + 8) - position.x),
            Float(Double(minimumY + maximumY) / 2 - position.y),
            Float(Double(address.z * 16 + 8) - position.z))
        let extent = SIMD3<Float>(8 + margin, Float(maximumY - minimumY) / 2 + margin, 8 + margin)
        if simd_dot(center, forward) + simd_dot(extent, abs(forward)) < 0.1 { return false }
        if let span = orthographicSpan {
            let midpoint = (horizontal.x + horizontal.y) * span * aspect / 4
            let half = (horizontal.y - horizontal.x) * span * aspect / 4
            return abs(simd_dot(center, right) - midpoint) - simd_dot(extent, abs(right)) <= half
                && abs(simd_dot(center, up)) - simd_dot(extent, abs(up)) <= span / 2
        }
        for plane in planes {
            if simd_dot(center, plane) + simd_dot(extent, abs(plane)) < 0 { return false }
        }
        return true
    }
}
