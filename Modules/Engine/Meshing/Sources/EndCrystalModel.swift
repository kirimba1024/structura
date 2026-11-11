import Assets
import Minecraft
import WorldModel
import simd

package enum EndCrystalModel {
    package static func transforms(at age: Float) -> [simd_float4x4] {
        let spin = simd_float4x4(simd_quatf(angle: age * 3 * .pi / 180, axis: SIMD3(0, 1, 0)))
        let sine = MinecraftMath.sine(age * 0.2) / 2 + 0.5
        let bob = (sine * sine + sine) * 0.4 - 1.4
        var base = simd_float4x4(diagonal: SIMD4<Float>(2, 2, 2, 1))
        base.columns.3.y = -1
        var translation = matrix_identity_float4x4
        translation.columns.3.y = 1.5 + bob / 2
        let diagonal = simd_float4x4(simd_quatf(angle: .pi / 3, axis: simd_normalize(SIMD3<Float>(1, 0, 1))))
        let scale = simd_float4x4(diagonal: SIMD4<Float>(0.875, 0.875, 0.875, 1))
        let outer = base * spin * translation * diagonal
        let inner = outer * scale * diagonal * spin
        let core = inner * scale * diagonal * spin
        return [base, outer, inner, core]
    }

    static func component(_ program: EntityPartMotion.Program?) -> Int? {
        switch program {
        case .crystalOuter: 1
        case .crystalInner: 2
        case .crystalCore: 3
        default: nil
        }
    }

    static func motion(_ component: Int) -> EntityPartMotion {
        EntityPartMotion(joints: [
            .init(
                parent: matrix_identity_float4x4, rest: [0, 0, 0, 0, 0, 0, 1, 1, 1], channels: [],
                program: [.crystalOuter, .crystalInner, .crystalCore][component])
        ])
    }

    package static func geometry(_ root: ModelPart, data: NBT, age: Float = 0) -> [[[Float]]]? {
        guard let base = root.children["base"], let glass = root.children["glass"], let core = root.children["cube"] else { return nil }
        let matrices = transforms(at: age)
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
