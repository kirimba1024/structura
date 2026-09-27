import Foundation

struct EntityItems {
    let library: ObjectModels
    let materials: MaterialLibrary?

    func quads(_ entity: WorldEntity) -> [ObjectQuad]? {
        let kind = entity.id.replacingOccurrences(of: "minecraft:",with: "")
        if kind == "falling_block" || kind == "tnt" {
            let data = entity.data["BlockState"] ?? entity.data["block_state"]
            guard let name = data?["Name"]?.text ?? (kind == "tnt" ? "minecraft:tnt" : nil), let materials else { return nil }
            var properties: [String:String] = [:]
            if case .compound(let fields)? = data?["Properties"] { properties = fields.compactMapValues(\.text) }
            let state = BlockState(name: name,properties: properties), block = RenderBlock(state: state,materials: materials)
            guard let shapes = materials.models?.quads, !block.groups.isEmpty else { return nil }
            let seed = TerrainMesher.seed(x: Int(floor(entity.position.x)),y: Int(floor(entity.position.y)),z: Int(floor(entity.position.z)))
            return block.groups.flatMap { group in group.choose(seed).faces.map { face in
                let texture = "block/"+materials.textures[Int(face.texture)].name
                let points: [SIMD3<Float>], uv: [SIMD2<Float>]
                if face.shape >= 2 {
                    let shape = shapes[Int(face.shape)-2]
                    points = [shape.p0,shape.p1,shape.p2,shape.p3].map { SIMD3($0.x,$0.y,$0.z) }
                    uv = [shape.uv0,shape.uv1,shape.uv2,shape.uv3]
                } else {
                    points = ModelGeometry.points(face.direction,lo: .zero,hi: SIMD3(repeating: 1))
                    uv = [SIMD2(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)]
                }
                return ObjectQuad(points: points.map { $0-SIMD3(0.5,0,0.5) },
                    uv: uv.map { library.atlas.uv($0,texture: texture,normalized: true) },
                    tint: face.tinted ? block.tint : 0xffffffff)
            } }
        }
        if kind == "item" {
            let stack = entity.data["Item"] ?? entity.data["item"]
            guard let id = stack?["id"]?.text else { return [] }
            let name = id.replacingOccurrences(of: "minecraft:",with: "")
            let candidates = ["item/"+name,"block/"+name,"block/"+name+"_side"]
            guard let texture = candidates.first(where: { library.atlas.tiles[$0] != nil }) else { return nil }
            let uv = [SIMD2<Float>(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)].map { library.atlas.uv($0,texture: texture,normalized: true) }
            return (0..<2).map { axis in
                let p: [SIMD3<Float>] = axis == 0 ? [SIMD3(-0.25,0,0),SIMD3(0.25,0,0),SIMD3(0.25,0.5,0),SIMD3(-0.25,0.5,0)] :
                    [SIMD3(0,0,-0.25),SIMD3(0,0,0.25),SIMD3(0,0.5,0.25),SIMD3(0,0.5,-0.25)]
                return ObjectQuad(points: p,uv: uv)
            }
        }
        return nil
    }
}
