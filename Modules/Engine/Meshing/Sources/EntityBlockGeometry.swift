import RenderStyle
import Assets
import Formats
import WorldModel
import Foundation

extension EntityItems {
    func block(_ input: BlockState,seed: UInt64 = 0) -> [ObjectQuad]? {
        guard let materials else { return nil }
        let defaults = (try? BlockCatalog.shared.get().blocks[input.name]?.defaults) ?? [:]
        let state = BlockState(name: input.name,properties: defaults.merging(input.properties) { _,saved in saved })
        if state.isAir || state.isOmitted { return [] }
        var result = library.block(state).map { BlockObjectDetails.orient($0,state: state) } ?? []
        let block = RenderBlock(state: state,materials: materials)
        if !block.groups.isEmpty {
            guard let shapes = materials.models?.quads else { return nil }
            for group in block.groups { for face in group.choose(seed).faces {
                guard materials.textures.indices.contains(Int(face.texture)) else { return nil }
                let texture = "block/"+materials.textures[Int(face.texture)].name
                guard library.atlas.tiles[texture] != nil else { return nil }
                let points: [SIMD3<Float>],uv: [SIMD2<Float>]
                if face.shape >= RenderModelShapeOffset {
                    guard shapes.indices.contains(Int(face.shape)-Int(RenderModelShapeOffset)) else { return nil }
                    let shape = shapes[Int(face.shape)-Int(RenderModelShapeOffset)]
                    points = [shape.p0,shape.p1,shape.p2,shape.p3].map { SIMD3($0.x,$0.y,$0.z) }
                    uv = [shape.uv0,shape.uv1,shape.uv2,shape.uv3]
                } else {
                    points = ModelGeometry.points(face.direction,lo: .zero,hi: SIMD3(repeating: 1))
                    uv = [SIMD2(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)]
                }
                result.append(ObjectQuad(points: points,uv: uv.map { library.atlas.uv($0,texture: texture,normalized: true) },
                    tint: face.tinted ? block.tint : 0xffffffff))
            } }
        }
        guard !result.isEmpty else { return nil }
        return result.map { $0.translated(SIMD3(-0.5,0,-0.5)) }
    }
}
