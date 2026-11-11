import Foundation
import RenderStyle
import simd

package enum EffectThumbnail {
    package static func image(_ effect: EntityEffect, side: Int = 64, yaw: Float = 0.64) -> RasterImage {
        let side = min(128, max(16, side))
        let kind = UInt32(effect.kind.rawValue)
        let forward = simd_normalize(SIMD3<Float>(-sin(yaw), -0.55, -cos(yaw)))
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let points = (0..<(effect.kind == .lightning ? 17 : 64)).map { index -> SIMD3<Float> in
            let point = RenderEffectPosition(kind, UInt32(index), effect.radius, 0)
            return SIMD3(point.x, point.y, point.z)
        }
        let lower = points.reduce(SIMD3<Float>(repeating: .infinity), min)
        let upper = points.reduce(SIMD3<Float>(repeating: -.infinity), max)
        let center = (lower + upper) / 2
        let scale = Float(side - 12) / max(0.1, simd_length(upper - lower))
        let color = effect.kind == .lightning ? SIMD3<Float>(0.3, 0.4, 0.85) : effect.kind == .firework ? SIMD3(0.9, 0.5, 0.1) : effect.color
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let projected = points.map { point -> SIMD2<Int> in
            let value = point - center
            return SIMD2(Int((Float(side) / 2 + simd_dot(value, right) * scale).rounded()), Int((Float(side) / 2 - simd_dot(value, up) * scale).rounded()))
        }
        func dot(_ x: Int, _ y: Int) {
            for dy in -1...1 {
                for dx in -1...1 where (0..<side).contains(x + dx) && (0..<side).contains(y + dy) {
                    let index = ((x + dx) + (y + dy) * side) * 4
                    for channel in 0..<3 { pixels[index + channel] = UInt8((color[channel] * 255).rounded()) }
                    pixels[index + 3] = 255
                }
            }
        }
        for (index, point) in projected.enumerated() {
            if effect.kind == .lightning, index > 0 {
                let before = projected[index - 1]
                let steps = max(1, max(abs(point.x - before.x), abs(point.y - before.y)))
                for step in 0...steps { dot(before.x + (point.x - before.x) * step / steps, before.y + (point.y - before.y) * step / steps) }
            } else {
                dot(point.x, point.y)
            }
        }
        return RasterImage(width: side, height: side, pixels: pixels)
    }
}
