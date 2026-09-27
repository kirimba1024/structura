import Foundation
import simd

struct ObjectMesher {
    let library: ObjectModels
    var materials: MaterialLibrary? = nil
    private var maximumQuads: Int { (16 << 20)/MemoryLayout<ObjectQuad>.stride }

    func attach(to source: TerrainPacket,column: ChunkColumn) throws -> TerrainPacket {
        var packet = source, quads: [ObjectQuad] = [], approximate = source.approximateStates
        let data = Dictionary(column.blockEntities.map { ($0.position,$0.data) },uniquingKeysWith: { _,last in last })
        func append(_ part: [ObjectQuad],offset: SIMD3<Float>) throws {
            guard quads.count+part.count <= maximumQuads else {
                throw WorldError.invalid("Object geometry exceeds the per-column budget")
            }
            quads.append(contentsOf: part.map { $0.translated(offset) })
        }
        for sy in column.sections.keys.sorted() {
            let section = column.sections[sy]!
            let shapes = section.palette.map { library.block($0) }
            if shapes.allSatisfy({ $0 == nil }) { continue }
            for (index,id) in section.indices.enumerated() {
                guard let shape = shapes[Int(id)] else { continue }
                let x = index & 15, z = index>>4 & 15, y = sy*16+(index>>8)
                let position = BlockPosition(x: column.address.x*16+x,y: y,z: column.address.z*16+z)
                let state = section.palette[Int(id)]
                let parts = BlockObjectDetails(library: library).apply(shape,state: state,data: data[position],approximate: &approximate)
                let angle: Float = state.name.hasSuffix("shulker_box") ? Float(0) :
                    Float(state.properties["rotation"] ?? "").map { $0*22.5 } ??
                    ["north":Float(0),"east":90,"south":180,"west":270][state.properties["facing"] ?? "north"] ?? 0
                try append(parts.map { $0.rotated(degrees: angle) },offset: SIMD3(Float(x),Float(y),Float(z)))
            }
        }
        for entity in column.entities {
            let kind = entity.id.replacingOccurrences(of: "minecraft:",with: "")
            let position = SIMD3<Float>(Float(entity.position.x-Double(column.address.x*16)),Float(entity.position.y),Float(entity.position.z-Double(column.address.z*16)))
            guard abs(position.x) < 64, abs(position.z) < 64, abs(position.y) < 2048 else {
                approximate.insert("Entity outside its stored column: "+entity.id); continue
            }
            if ["area_effect_cloud","marker","interaction"].contains(kind) { continue }
            if let details = EntityItems(library: library,materials: materials).quads(entity) {
                try append(details,offset: position); continue
            }
            guard let appearance = EntityAppearance(entity,models: library) else {
                approximate.insert("Entity: "+entity.id)
                try append(marker(),offset: position)
                continue
            }
            if appearance.baby { approximate.insert("Baby proportions: "+entity.id) }
            let boat = kind == "boat" || kind == "chest_boat", cart = kind.hasSuffix("minecart")
            let baseline: Float = boat ? 0 : cart ? 24 : 24.016
            let yaw = (boat || cart ? entity.yaw+90 : entity.yaw)*Float.pi/180
            let c = cos(yaw), s = sin(yaw), scale = appearance.scale
            func mesh(_ layer: String,_ texture: String,tint: UInt32 = 0xffffffff) -> [ObjectQuad] {
                guard let model = library.models[layer], library.atlas.tiles[texture] != nil else { return [] }
                return model.map { face in
                    let points = face.map { vertex -> SIMD3<Float> in
                        let x = -vertex[0]/16*scale, z = vertex[2]/16*scale
                        return SIMD3(c*x-s*z,(baseline-vertex[1])/16*scale,s*x+c*z)
                    }
                    return ObjectQuad(points: points,uv: face.map { library.atlas.uv(SIMD2($0[3],$0[4]),texture: texture,normalized: true) },tint: tint)
                }
            }
            try append(mesh(appearance.layer,appearance.texture),offset: position)
            if kind == "sheep", (entity.data["Sheared"]?.number ?? 0) == 0 {
                let color = max(0,min(15,entity.data["Color"]?.integer ?? 0))
                try append(mesh("SHEEP_FUR","entity/sheep/sheep_fur",tint: BlockObjectDetails.dyes[color]),offset: position)
            }
            if entity.data["ArmorItems"]?.items.contains(where: { $0["id"] != nil }) == true ||
               entity.data["HandItems"]?.items.contains(where: { $0["id"] != nil }) == true {
                approximate.insert("Equipment: "+entity.id)
            }
        }
        packet.objects = quads; packet.approximateStates = approximate
        if !quads.isEmpty {
            let ys = quads.flatMap { $0.points.map(\.y) }
            packet.minimumY = min(packet.minimumY,Int(floor(ys.min()!)))
            packet.maximumY = max(packet.maximumY,Int(ceil(ys.max()!))+1)
        }
        return packet
    }

    private func marker() -> [ObjectQuad] {
        let texture = "block/red_wool"
        return (0..<2).map { axis in
            let a: Float = -0.25, b: Float = 0.25
            let points: [SIMD3<Float>] = axis == 0 ? [SIMD3(a,0,0),SIMD3(b,0,0),SIMD3(b,0.5,0),SIMD3(a,0.5,0)] :
                [SIMD3(0,0,a),SIMD3(0,0,b),SIMD3(0,0.5,b),SIMD3(0,0.5,a)]
            return ObjectQuad(points: points,uv: [SIMD2<Float>(0,1),SIMD2(1,1),SIMD2(1,0),SIMD2(0,0)].map { library.atlas.uv($0,texture: texture,normalized: true) })
        }
    }
}
