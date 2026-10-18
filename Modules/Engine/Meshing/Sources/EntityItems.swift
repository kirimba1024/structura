import Voxel
import Minecraft
import Assets
import WorldModel
import Foundation

package struct EntityItems {
    package let library: ObjectModels
    package let materials: MaterialLibrary?

    package func stack(_ item: NBT) -> [ObjectQuad]? {
        guard let id = item["id"]?.text,id != "minecraft:air" else { return [] }
        let name = id.minecraftPath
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

    package func quads(_ entity: WorldEntity) -> [ObjectQuad]? {
        guard ResourceIdentifier(entity.id).namespace == "minecraft" else { return nil }
        if let special = special(entity) { return special }
        let kind = entity.id.minecraftPath
        if kind == "falling_block" || kind == "tnt" || kind == "block_display" {
            let data = entity.data["BlockState"] ?? entity.data["block_state"]
            if kind == "block_display",data == nil { return [] }
            guard let name = data?["Name"]?.text ?? (kind == "tnt" ? "minecraft:tnt" : kind == "falling_block" ? "minecraft:sand" : nil), let materials else { return nil }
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
            guard let item = entity.data["Item"] ?? entity.data["item"] else { return [] }
            guard let quads = stack(item) else { return nil }
            let angle = (entity.yaw+45)*Float.pi/180,c = cos(angle),s = sin(angle)
            return quads.map { quad in
                let points = quad.points.map { p in SIMD3((c*p.x-s*p.z)*0.5,p.y*0.5,(s*p.x+c*p.z)*0.5) }
                let g = quad.geometry
                return ObjectQuad(points: points,uv: [g.uv0,g.uv1,g.uv2,g.uv3],tint: quad.material.x)
            }
        }
        return nil
    }
    package init(library: ObjectModels, materials: MaterialLibrary?) {
        self.library = library
        self.materials = materials
    }
}
