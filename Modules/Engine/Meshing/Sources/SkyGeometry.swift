import Assets
import Foundation
import simd

package enum SkyGeometry {
    package static func stars() -> [SIMD4<Float>] {
        var random = LegacyRandom(seed: 10842)
        var vertices: [SIMD4<Float>] = []
        for _ in 0..<1500 {
            let direction = SIMD3(random.nextFloat() * 2 - 1, random.nextFloat() * 2 - 1, random.nextFloat() * 2 - 1)
            let size = 0.15 + random.nextFloat() * 0.1
            let distance = simd_length_squared(direction)
            guard distance < 1, distance > 0.01 else { continue }
            let normal = simd_normalize(direction)
            let center = normal * 100
            let axis = abs(normal.y) < 0.99 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let right = simd_normalize(simd_cross(normal, axis))
            let up = simd_cross(right, normal)
            let angle = Float(random.nextDouble()) * 2 * Float.pi
            let c = cos(angle)
            let s = sin(angle)
            let a = (right * c + up * s) * size
            let b = (up * c - right * s) * size
            let points = [center - a - b, center + a - b, center + a + b, center - a + b]
            for corner in [0, 1, 2, 0, 2, 3] { vertices.append(SIMD4(points[corner], 1)) }
        }
        return vertices
    }
}
