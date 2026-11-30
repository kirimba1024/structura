import Assets
import WorldModel
import simd

package enum EndCrystalModel {
    private static func transforms() -> [simd_float4x4] {
        var base = simd_float4x4(diagonal: SIMD4<Float>(2, 2, 2, 1))
        base.columns.3.y = -1
        var translation = matrix_identity_float4x4
        translation.columns.3.y = 0.95
        let diagonal = simd_float4x4(simd_quatf(angle: .pi / 3, axis: simd_normalize(SIMD3<Float>(1, 0, 1))))
        let scale = simd_float4x4(diagonal: SIMD4<Float>(0.875, 0.875, 0.875, 1))
        let outer = base * translation * diagonal
        let inner = outer * scale * diagonal
        let core = inner * scale * diagonal
        return [base, outer, inner, core]
    }

    package static func geometry(_ root: ModelPart, data: NBT) -> [[[Float]]]? {
        guard let base = root.children["base"], let glass = root.children["glass"], let core = root.children["cube"] else { return nil }
        let matrices = transforms()
        var faces: [[[Float]]] = []
        func append(_ part: ModelPart, matrix: simd_float4x4) {
            faces += ArticulatedModel.faces(part, data: .compound([:])).map { face in
                face.map { vertex in
                    let point = matrix * SIMD4(vertex[0] / 16, vertex[1] / 16, vertex[2] / 16, 1)
                    return [point.x, point.y, point.z, vertex[3], vertex[4]]
                }
            }
        }
        if data["ShowBottom"] != .byte(0) { append(base, matrix: matrices[0]) }
        append(glass, matrix: matrices[1])
        append(glass, matrix: matrices[2])
        append(core, matrix: matrices[3])
        return faces
    }
}
