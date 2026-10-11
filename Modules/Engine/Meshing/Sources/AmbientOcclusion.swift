import Voxel
import Assets
import RenderStyle
import Foundation

package enum AmbientOcclusion {
    private static let samples: [[SIMD3<Int>]] = (0..<6).map { face in
        let normal = [-1,1,-324,324,-18,18][face],axis = face/2
        let tangents = axis == 0 ? [1,2] : axis == 1 ? [0,2] : [0,1],strides = [1,324,18]
        return ModelGeometry.points(face,lo: .zero,hi: SIMD3(repeating: 1)).map { point in
            let a = strides[tangents[0]]*(point[tangents[0]] == 0 ? -1 : 1)
            let b = strides[tangents[1]]*(point[tangents[1]] == 0 ? -1 : 1)
            return SIMD3(normal+a,normal+b,normal+a+b)
        }
    }
    package static func packed(face: Int,center: Int,halo: [UInt32],solid: [Bool],corners: SIMD4<UInt8> = SIMD4(0,1,2,3)) -> UInt32 {
        guard face < 6 else { return 0 }
        var result: UInt32 = 0
        for corner in 0..<4 {
            let sample = samples[face][Int(corners[corner])]
            let sideA = solid[Int(halo[center+sample.x])],sideB = solid[Int(halo[center+sample.y])]
            let diagonal = solid[Int(halo[center+sample.z])]
            let level = sideA && sideB ? 3 : (sideA ? 1 : 0)+(sideB ? 1 : 0)+(diagonal ? 1 : 0)
            result |= UInt32(level) << (23+corner*2)
        }
        return result
    }

    package static func factor(_ surface: UInt32,corner: Int) -> Float { 1-Float(surface >> (23+corner*2) & 3)*RenderAmbientStep }
    package static func uniform(_ surface: UInt32) -> Bool {
        let first = surface >> 23 & 3
        return (1..<4).allSatisfy { surface >> (23+$0*2) & 3 == first }
    }
}
