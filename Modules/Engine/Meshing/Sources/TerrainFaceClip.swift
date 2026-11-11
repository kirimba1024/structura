import Assets
import Foundation
import RenderStyle

package enum TerrainFaceClip {
    package static let flag = UInt32(RenderFaceClipFlag)

    package static func remaining(_ covered: FaceMask, face: Int) -> [UInt32] {
        var rows = (0..<16).map { y in ~UInt16(truncatingIfNeeded: covered.bits[y / 4] >> ((y % 4) * 16)) }
        var result: [UInt32] = []
        for y in 0..<16 {
            while rows[y] != 0 {
                let x = rows[y].trailingZeroBitCount
                var width = 1
                while x + width < 16, rows[y] & (UInt16(1) << (x + width)) != 0 { width += 1 }
                let bits = UInt16(truncatingIfNeeded: ((UInt32(1) << width) - 1) << x)
                var height = 1
                while y + height < 16, rows[y + height] & bits == bits { height += 1 }
                for row in y..<(y + height) { rows[row] &= ~bits }
                let u0 = face == 1 || face == 4 ? 16 - x - width : x
                let u1 = u0 + width
                let v0 = face == 3 ? 16 - y - height : y
                let v1 = v0 + height
                result.append(RenderPackFaceClip(UInt32(u0), UInt32(u1), UInt32(v0), UInt32(v1)))
            }
        }
        return result
    }

    package static func valid(_ shape: UInt32) -> Bool {
        RenderValidFaceClip(shape) != 0
    }

    package static func rectangle(_ shape: UInt32) -> (lower: SIMD2<Float>, upper: SIMD2<Float>) {
        (
            SIMD2(Float(RenderFaceClipLowerU(shape)), Float(RenderFaceClipLowerV(shape))) / Float(RenderFaceClipScale),
            SIMD2(Float(RenderFaceClipUpperU(shape)), Float(RenderFaceClipUpperV(shape))) / Float(RenderFaceClipScale)
        )
    }
}
