import Foundation
import WorldModel
import simd

package enum ShulkerPose {
    private static let lids: [SIMD2<Float>] = (0...100).map { peek in
        let progress = Float(peek) * 0.01
        let angle = (0.5 + progress) * Float(3.1415927)
        let index = Int(angle * 10430.378) & 65535
        let sine = Float(sin(Double(index) * Double.pi * 2 / 65536))
        let closed = sine - 1
        let rotation = progress > 0.3 ? closed * closed * closed * closed * Float(3.1415927) * 0.125 : 0
        return SIMD2(16 + sine * 8, rotation)
    }

    package static func active(_ data: NBT) -> Bool {
        data["id"]?.text == "minecraft:shulker" && integer(data["Peek"], within: 0...100) != nil
    }

    package static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        guard active(data), let peek = integer(data["Peek"], within: 0...100) else { return original }
        var result = original
        if name == "lid" {
            result[1] = lids[peek].x
            result[4] = lids[peek].y
        } else if name == "head" {
            let yaw = data["Rotation"]?.items.first?.number ?? 0
            result[4] = yaw.isFinite ? Float(yaw.truncatingRemainder(dividingBy: 360)-180)*0.017453292 : -3.1415927
        }
        return result
    }

    package static func attachment(_ data: NBT, baseline: Float) -> simd_float4x4? {
        guard data["id"]?.text == "minecraft:shulker", let face = integer(data["AttachFace"], within: 0...5), face != 0 else { return nil }
        let q: SIMD4<Float>
        switch face {
        case 1: q = SIMD4(1, 0, 0, 0)
        case 2: q = SIMD4(0.70710677, 0, 0, 0.70710677)
        case 3: q = SIMD4(0, -0.70710677, 0.70710677, 0)
        case 4: q = SIMD4(0.49999997, 0.49999997, -0.49999997, 0.49999997)
        default: q = SIMD4(0.49999997, -0.49999997, 0.49999997, 0.49999997)
        }
        let pivot = SIMD3<Float>(0, baseline - 8, 0)
        var result = simd_float4x4(simd_quatf(ix: -q.x, iy: -q.y, iz: q.z, r: q.w))
        let rotated = result * SIMD4(pivot, 0)
        result.columns.3 = SIMD4(pivot - SIMD3(rotated.x, rotated.y, rotated.z), 1)
        return result
    }

    private static func integer(_ value: NBT?, within range: ClosedRange<Int>) -> Int? {
        guard let value else { return 0 }
        switch value {
        case .byte, .short, .int, .long:
            guard let number = value.integer, range.contains(number) else { return nil }
            return number
        default: return nil
        }
    }
}
