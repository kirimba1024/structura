import Assets
import Formats
import Foundation
import RenderStyle
import WorldModel

extension EntityItems {
    func block(_ input: BlockState, seed: UInt64 = 0, blockEntity: Bool = true) -> [ObjectQuad]? {
        guard let materials, case .success(let catalog) = materials.blockCatalog else { return nil }
        let input = LegacyBlockContext.displayState(input) ?? input
        let defaults = catalog.blocks[input.name]?.defaults ?? [:]
        let state = BlockState(name: input.name, properties: defaults.merging(input.properties) { _, saved in saved })
        if state.isAir || state.isOmitted { return [] }
        var result = blockEntity ? library.block(state).map { BlockObjectDetails.orient($0, state: state) } ?? [] : []
        let block = RenderBlock(state: state, materials: materials)
        if !blockEntity, block.approximate { return nil }
        if !block.groups.isEmpty {
            guard let shapes = materials.models?.quads else { return nil }
            for group in block.groups {
                for face in group.choose(seed).faces {
                    guard materials.textures.indices.contains(Int(face.texture)) else { return nil }
                    let points: [SIMD3<Float>]
                    let uv: [SIMD2<Float>]
                    if face.shape >= RenderModelShapeOffset {
                        guard shapes.indices.contains(Int(face.shape) - Int(RenderModelShapeOffset)) else { return nil }
                        let shape = shapes[Int(face.shape) - Int(RenderModelShapeOffset)]
                        points = [shape.p0, shape.p1, shape.p2, shape.p3].map { SIMD3($0.x, $0.y, $0.z) }
                        uv = [shape.uv0, shape.uv1, shape.uv2, shape.uv3]
                    } else {
                        points = ModelGeometry.points(face.direction, lo: .zero, hi: SIMD3(repeating: 1))
                        uv = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
                    }
                    result.append(
                        ObjectQuad(
                            points: points, uv: uv, tint: face.tinted ? block.tint : 0xffff_ffff,
                            surface: block.surface(for: face).material
                        ).textured(face.texture))
                }
            }
        }
        guard !result.isEmpty else { return blockEntity ? nil : [] }
        return result.map { $0.translated(SIMD3(-0.5, 0, -0.5)) }
    }
}
