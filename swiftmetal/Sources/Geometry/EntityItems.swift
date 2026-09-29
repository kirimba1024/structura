import Foundation

struct EntityItems {
    let library: ObjectModels
    let materials: MaterialLibrary?

    func stack(_ item: NBT) -> [ObjectQuad]? {
        guard let id = item["id"]?.text,id != "minecraft:air" else { return [] }
        let name = id.replacingOccurrences(of: "minecraft:",with: "")
        guard let texture = ["item/"+name,"block/"+name,"block/"+name+"_side"].first(where: { library.atlas.tiles[$0] != nil }),let tile = library.atlas.tiles[texture] else { return nil }
        let width = Int(tile.size.x),height = Int(tile.size.y)
        guard width <= 128,height <= 128 else { return nil }
        func opaque(_ x: Int,_ y: Int) -> Bool {
            guard (0..<width).contains(x),(0..<height).contains(y) else { return false }
            return library.atlas.pixels[(Int(tile.origin.x)+x+(Int(tile.origin.y)+y)*library.atlas.width)*4+3] >= 128
        }
        func quad(_ points: [SIMD3<Float>],_ uv: [SIMD2<Float>]) -> ObjectQuad {
            ObjectQuad(points: points,uv: uv.map { library.atlas.uv($0,texture: texture,normalized: true) })
        }
        let front = [SIMD3<Float>(-0.5,0,0.03125),SIMD3(0.5,0,0.03125),SIMD3(0.5,1,0.03125),SIMD3(-0.5,1,0.03125)]
        let uv: [SIMD2<Float>] = [SIMD2(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)]
        var result = [quad(front,uv),quad(front.reversed().map { SIMD3($0.x,$0.y,-$0.z) },Array(uv.reversed()))]
        for y in 0..<height { for x in 0..<width where opaque(x,y) {
            let left = Float(x)/Float(width)-0.5,right = Float(x+1)/Float(width)-0.5,top = 1-Float(y)/Float(height),bottom = 1-Float(y+1)/Float(height)
            let edges = [(x-1,y,SIMD2(left,bottom),SIMD2(left,top)),(x+1,y,SIMD2(right,top),SIMD2(right,bottom)),(x,y-1,SIMD2(left,top),SIMD2(right,top)),(x,y+1,SIMD2(right,bottom),SIMD2(left,bottom))]
            for (nx,ny,a,b) in edges where !opaque(nx,ny) {
                let points = [SIMD3(a.x,a.y,-0.03125),SIMD3(b.x,b.y,-0.03125),SIMD3(b.x,b.y,0.03125),SIMD3(a.x,a.y,0.03125)]
                let texel = SIMD2((Float(x)+0.5)/Float(width),(Float(y)+0.5)/Float(height))
                result.append(quad(points,[texel,texel,texel,texel]))
            }
        } }
        return result
    }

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
