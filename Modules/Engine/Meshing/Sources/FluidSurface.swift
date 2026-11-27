import Foundation
import RenderStyle
import Voxel
import WorldModel

package enum FluidSurface {
    package static let flag: UInt32 = UInt32(RenderFluidShape)

    package static func levelHeight(_ state: BlockState) -> Float {
        let level = Int(state.properties["level"] ?? "0") ?? 0
        return Float(8 - (level >= 8 ? 0 : min(7, max(0, level)))) / 9
    }
    package static func flatHeight(_ shape: UInt32) -> UInt32? {
        guard shape & (RenderFluidShape | RenderMergedShape | RenderFluidFlowFlag) == flag else { return nil }
        let first = shape & RenderFluidCornerMask
        return (1..<4).allSatisfy({ shape >> ($0 * Int(RenderFluidCornerBits)) & RenderFluidCornerMask == first }) ? first : nil
    }

    package static func flow(at center: Int, kind: Int, halo: [UInt32], kinds: [Int], heights: [Float], motionBlocking: (Int) -> Bool) -> SIMD2<Double> {
        let own = heights[Int(halo[center])]
        var result = SIMD2<Double>.zero
        for (x, z) in [(0, -1), (0, 1), (-1, 0), (1, 0)] {
            let index = center + x + z * SectionHalo.side
            let id = Int(halo[index])
            guard kinds[id] == 0 || kinds[id] == kind else { continue }
            let height = kinds[id] == kind ? heights[id] : 0
            var difference: Float = 0
            if height > 0 {
                difference = own - height
            } else if !motionBlocking(id) {
                let below = Int(halo[index - SectionHalo.layer])
                if kinds[below] == kind { difference = own - (heights[below] - Float(8) / 9) }
            }
            result += SIMD2(Double(x), Double(z)) * Double(difference)
        }
        return result
    }

    package static func flowAngle(_ flow: SIMD2<Double>) -> UInt32? {
        guard flow.x * flow.x + flow.y * flow.y >= 0.00000001 else { return nil }
        let angle = atan2(flow.y, flow.x) - Double.pi / 2
        return UInt32(Int((angle * 256 / (Double.pi * 2)).rounded()) & 255) << RenderFluidFlowShift
    }
    package static func shape(at center: Int, kind: Int, halo: [UInt32], kinds: [Int], heights: [Float], solid: (Int) -> Bool) -> UInt32 {
        func height(_ index: Int) -> Float {
            let id = Int(halo[index])
            if kinds[id] != kind { return solid(id) ? -1 : 0 }
            if kinds[Int(halo[index + SectionHalo.layer])] == kind { return 1 }
            return heights[id]
        }
        let own = height(center)
        var packed = flag
        for corner in 0..<4 {
            let dx = corner & 1 == 0 ? -1 : 1
            let dz = corner & 2 == 0 ? -SectionHalo.side : SectionHalo.side
            let a = height(center + dx)
            let b = height(center + dz)
            let values = SIMD4(own, a, b, a > 0 || b > 0 ? height(center + dx + dz) : -1)
            var sum: Float = 0
            var weight: Float = 0
            var full = false
            for i in 0..<4 where values[i] >= 0 {
                let value = values[i]
                full = full || value == 1
                let w: Float = value >= 0.8 ? 10 : 1
                sum += value * w
                weight += w
            }
            let value: Float = full ? 1 : weight > 0 ? sum / weight : 0
            packed |= UInt32((value * Float(RenderFluidCornerMask)).rounded()) << (corner * Int(RenderFluidCornerBits))
        }
        return packed
    }

    package static func height(_ shape: UInt32, x: Float, z: Float) -> Float {
        let corner = (x > 0.5 ? 1 : 0) + (z > 0.5 ? 2 : 0)
        return Float(shape >> (corner * Int(RenderFluidCornerBits)) & RenderFluidCornerMask) / Float(RenderFluidCornerMask)
    }
}
