import Foundation
import simd

package struct EntityPartMotion: Hashable,Sendable {
    package let pivot: SIMD4<Float>
    package let axis: SIMD4<Float>
    package init(pivot: SIMD3<Float>,axis: SIMD3<Float>,amplitude: Float) {
        self.pivot = SIMD4(pivot,0)
        self.axis = SIMD4(simd_normalize(axis),amplitude)
    }
    private init(pivot: SIMD4<Float>,axis: SIMD4<Float>) { self.pivot = pivot; self.axis = axis }
    package func translated(_ offset: SIMD3<Float>) -> Self { Self(pivot: pivot+SIMD4(offset,0),axis: axis) }
    package var valid: Bool {
        (0..<4).allSatisfy { pivot[$0].isFinite && abs(pivot[$0]) <= 65536 && axis[$0].isFinite } &&
            abs(simd_length(SIMD3(axis.x,axis.y,axis.z))-1) < 0.0001 && abs(axis.w) <= 0.1
    }
}
