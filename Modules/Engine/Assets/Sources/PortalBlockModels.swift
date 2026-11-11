import Foundation
import RenderStyle
import simd

package enum PortalBlockModels {
    package static func make(name: String, texture: UInt16, offset: Int) -> (model: BakedModel, quads: [ModelQuad])? {
        guard name == "minecraft:end_portal" || name == "minecraft:end_gateway" else { return nil }
        let gateway = name == "minecraft:end_gateway"
        let sides = gateway ? Array(0..<6) : [2, 3]
        var quads: [ModelQuad] = []
        var faces: [ModelFace] = []
        let uv: [SIMD2<Float>] = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
        for side in sides {
            let lower = SIMD3<Float>(0, gateway ? 0 : 0.375, 0)
            let upper = SIMD3<Float>(1, gateway ? 1 : 0.75, 1)
            let points = ModelGeometry.points(side, lo: lower, hi: upper)
            quads.append(
                ModelQuad(
                    p0: SIMD4(points[0], 1), p1: SIMD4(points[1], 1), p2: SIMD4(points[2], 1), p3: SIMD4(points[3], 1),
                    uv0: uv[0], uv1: uv[1], uv2: uv[2], uv3: uv[3]))
            faces.append(
                ModelFace(
                    shape: UInt32(offset + quads.count - 1) + RenderModelShapeOffset, texture: texture, direction: side,
                    cull: gateway ? side : nil, coverage: gateway ? .full : FaceMask(), tinted: false))
        }
        return (
            BakedModel(
                faces: faces, boundary: Array(repeating: FaceMask(), count: 6), occlusion: Array(repeating: FaceMask(), count: 6),
                missing: false, contained: true), quads
        )
    }
}
