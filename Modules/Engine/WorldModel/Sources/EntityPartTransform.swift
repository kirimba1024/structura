import Foundation
import simd

package struct EntityPartTransform: Codable, Hashable, Sendable {
    package let x: SIMD4<Float>
    package let y: SIMD4<Float>
    package let z: SIMD4<Float>

    package init(_ matrix: simd_float4x4) {
        let rows = matrix.transpose
        x = rows.columns.0
        y = rows.columns.1
        z = rows.columns.2
    }

    package var matrix: simd_float4x4 { simd_float4x4(x, y, z, SIMD4(0, 0, 0, 1)).transpose }
    package func point(_ value: SIMD3<Float>) -> SIMD3<Float> {
        let point = SIMD4(value, 1)
        return SIMD3(simd_dot(x, point), simd_dot(y, point), simd_dot(z, point))
    }
    package var valid: Bool { [x, y, z].allSatisfy { row in (0..<4).allSatisfy { row[$0].isFinite && abs(row[$0]) <= 1_048_576 } } }

    package static func local(_ values: [Float]) -> simd_float4x4 {
        local(
            translation: SIMD3(values[0], values[1], values[2]), rotation: SIMD3(values[3], values[4], values[5]), scale: SIMD3(values[6], values[7], values[8])
        )
    }

    package static func local(translation: SIMD3<Float>, rotation: SIMD3<Float>, scale: SIMD3<Float>) -> simd_float4x4 {
        let rx = simd_float4x4(simd_quatf(angle: rotation.x, axis: SIMD3(1, 0, 0)))
        let ry = simd_float4x4(simd_quatf(angle: rotation.y, axis: SIMD3(0, 1, 0)))
        let rz = simd_float4x4(simd_quatf(angle: rotation.z, axis: SIMD3(0, 0, 1)))
        var offset = matrix_identity_float4x4
        offset.columns.3 = SIMD4(translation, 1)
        return offset * rz * ry * rx * simd_float4x4(diagonal: SIMD4(scale, 1))
    }
}
