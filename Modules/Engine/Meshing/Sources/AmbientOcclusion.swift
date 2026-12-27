import Assets
import Foundation
import RenderStyle
import Voxel

package enum AmbientOcclusion {
    private static let samples = SectionHalo.cornerOffsets.enumerated().map { face, offsets in
        let normal = SIMD3(repeating: SectionHalo.neighbors[face])
        return offsets.map { normal &+ $0 }
    }

    package static func packed(face: Int, center: Int, halo: [UInt32], solid: [Bool], corners: SIMD4<UInt8> = SIMD4(0, 1, 2, 3)) -> UInt32 {
        guard face < 6 else { return 0 }
        var result: UInt32 = 0
        for corner in 0..<4 {
            let sample = samples[face][Int(corners[corner])]
            let sideA = solid[Int(halo[center + sample.x])]
            let sideB = solid[Int(halo[center + sample.y])]
            let diagonal = solid[Int(halo[center + sample.z])]
            let level = sideA && sideB ? 3 : (sideA ? 1 : 0) + (sideB ? 1 : 0) + (diagonal ? 1 : 0)
            result |= UInt32(level) << (Int(RenderAmbientShift) + corner * Int(RenderAmbientBits))
        }
        return result
    }

    package static func factor(_ surface: UInt32, corner: Int) -> Float {
        1 - Float(surface >> (Int(RenderAmbientShift) + corner * Int(RenderAmbientBits)) & RenderAmbientMask) * RenderAmbientStep
    }
    package static func uniform(_ surface: UInt32) -> Bool {
        let first = surface >> RenderAmbientShift & RenderAmbientMask
        return (1..<4).allSatisfy { surface >> (Int(RenderAmbientShift) + $0 * Int(RenderAmbientBits)) & RenderAmbientMask == first }
    }
}
