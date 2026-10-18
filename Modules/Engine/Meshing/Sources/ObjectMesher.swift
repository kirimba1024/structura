import Voxel
import Minecraft
import Formats
import Assets
import WorldModel
import Foundation
import simd

package struct ObjectMesher {
    package let library: ObjectModels
    package var materials: MaterialLibrary? = nil

    package func attach(to source: TerrainPacket,column: ChunkColumn,cells: Set<BlockPosition>? = nil,animate: Bool = false,check: @Sendable () throws -> Void = {}) throws -> TerrainPacket {
        try check()
        var packet = source, quads: [ObjectQuad] = [], approximate = source.approximateStates, creatures = false,entityBudgetReached = false
        var motions: [EntityPartMotion] = [],motionIndices: [EntityPartMotion: UInt32] = [:]
        let data = Dictionary(column.blockEntities.map { ($0.position,$0.data) },uniquingKeysWith: { _,last in last })
        func append(_ part: [ObjectQuad],offset: SIMD3<Float>) throws {
            try check()
            if creatures && entityBudgetReached { return }
            guard (quads.count+part.count)*MemoryLayout<ObjectQuad>.stride+motions.count*MemoryLayout<EntityPartMotion>.stride <= 16 << 20 else {
                if creatures { entityBudgetReached = true; return }
                throw WorldError.invalid("Object geometry exceeds the per-column budget")
            }
            let point = SIMD3(Int(floor(offset.x)),Int(floor(offset.y+(creatures ? 1 : 0))),Int(floor(offset.z)))
            let light = column.savedLight(x: point.x,y: point.y,z: point.z)
            quads.append(contentsOf: part.map { (creatures ? $0.translated(offset).creature() : $0.translated(offset).block(at: SIMD3(Int(offset.x),Int(offset.y),Int(offset.z)))).lit(light) })
        }
        let selectedSections = cells.map { Set($0.filter { $0.column == column.address }.map(\.section)) }
        for sy in column.sections.keys.sorted() {
            if let selectedSections,!selectedSections.contains(sy) { continue }
            try check()
            let section = column.sections[sy]!
            let shapes = try section.palette.enumerated().map { index,state in
                if index & 63 == 0 { try check() }
                return library.block(state)
            }
            if shapes.allSatisfy({ $0 == nil }) { continue }
            for (index,id) in section.indices.enumerated() {
                if index & 255 == 0 { try check() }
                guard let shape = shapes[Int(id)] else { continue }
                let x = index & 15, z = index>>4 & 15, y = sy*16+(index>>8)
                let position = BlockPosition(x: column.address.x*16+x,y: y,z: column.address.z*16+z)
                if let cells,!cells.contains(position) { continue }
                let state = section.palette[Int(id)]
                let parts = BlockObjectDetails(library: library).apply(shape,state: state,data: data[position],approximate: &approximate)
                let angle: Float = state.name.hasSuffix("shulker_box") ? Float(0) :
                    Float(state.properties["rotation"] ?? "").map { $0*22.5 } ??
                    ["north":Float(0),"east":90,"south":180,"west":270][state.properties["facing"] ?? "north"] ?? 0
                try append(parts.map { $0.rotated(degrees: angle) },offset: SIMD3(Float(x),Float(y),Float(z)))
            }
        }
        creatures = true
        var entityRanges: [EntityMeshRange] = []
        for entity in column.entities {
            try check()
            if entityBudgetReached { break }
            let start = quads.count
            let key = try EntityTree.digest(EntityTree.renderNode(entity.data))
            defer {
                if entityBudgetReached { quads.removeLast(quads.count-start) }
                else if start < quads.count { entityRanges.append(EntityMeshRange(key: key,quads: start..<quads.count)) }
            }
            let kind = entity.id.minecraftPath
            if let effect = try EntityEffect.read(entity),packet.effects.count < EntityEffect.columnLimit {
                packet.effects.append(effect)
                packet.minimumY = min(packet.minimumY,Int(floor(effect.position.y)))
                packet.maximumY = max(packet.maximumY,Int(ceil(effect.position.y))+33)
            }
            let position = SIMD3<Float>(Float(entity.position.x-Double(column.address.x*16)),Float(entity.position.y),Float(entity.position.z-Double(column.address.z*16)))
            guard abs(position.x) < 64, abs(position.z) < 64, abs(position.y) < 2048 else {
                approximate.insert("Entity outside its stored column: "+entity.id); continue
            }
            if ["area_effect_cloud","lightning_bolt","marker","interaction"].contains(kind) { continue }
            if let details = EntityItems(library: library,materials: materials).quads(entity) {
                try append(details,offset: position); continue
            }
            guard let appearance = EntityAppearance(entity,models: library) else {
                approximate.insert("Entity: "+entity.id)
                try append(marker(),offset: position)
                continue
            }
            if appearance.baby && !appearance.exactBaby { approximate.insert("Baby proportions: "+entity.id) }
            let boat = kind == "boat" || kind == "chest_boat", cart = kind.hasSuffix("minecart")
            let baseline: Float = boat ? 0 : cart ? 24 : 24.016
            let yaw = (boat || cart ? entity.yaw+90 : entity.yaw)*Float.pi/180
            let c = cos(yaw), s = sin(yaw), scale = appearance.scale
            func point(_ vertex: SIMD3<Float>) -> SIMD3<Float> {
                let x = -vertex.x/16*scale,z = vertex.z/16*scale
                return SIMD3(c*x-s*z,(baseline-vertex.y)/16*scale,s*x+c*z)
            }
            func motionIndex(_ native: EntityPartMotion?) -> UInt32 {
                guard animate,let native else { return 0 }
                let x = -native.axis.x,z = native.axis.z
                let motion = EntityPartMotion(pivot: point(SIMD3(native.pivot.x,native.pivot.y,native.pivot.z))+position,
                    axis: SIMD3(c*x-s*z,-native.axis.y,s*x+c*z),amplitude: native.axis.w)
                if let index = motionIndices[motion] { return index }
                guard motion.valid,motions.count < 4096 else { return 0 }
                motions.append(motion); let index = UInt32(motions.count); motionIndices[motion] = index
                return index
            }
            func mesh(_ layer: String,_ texture: String,tint: UInt32 = 0xffffffff,only: Set<String>? = nil) -> [ObjectQuad] {
                let young = appearance.exactBaby ? library.models[layer+"_BABY"] : nil
                guard let model = young ?? library.models[layer], library.atlas.tiles[texture] != nil else { return [] }
                let hierarchy = library.parts[layer+(young == nil ? "" : "_BABY")]
                let needsPose = animate || only != nil || EntityModelParts.requiresPose(entity.data)
                func quad(_ vertices: [[Float]],motion: EntityPartMotion?) -> ObjectQuad {
                    let points = vertices.map { point(SIMD3($0[0],$0[1],$0[2])) }
                    return ObjectQuad(points: points,uv: vertices.map { library.atlas.uv(SIMD2($0[3],$0[4]),texture: texture,normalized: true) },tint: tint,singleSided: kind != "chicken").motion(motionIndex(motion))
                }
                if needsPose,let hierarchy { return ArticulatedModel.geometry(hierarchy,data: entity.data,only: only,animate: animate).map { quad($0.vertices,motion: $0.motion) } }
                return model.map { quad($0,motion: nil) }
            }
            let equipment = EntityEquipment(entity.data),visible = (entity.data["Invisible"]?.integer ?? entity.data["invisible"]?.integer ?? 0) == 0
            if visible {
                let body: Set<String>? = kind == "player" ? ["head","hat","body","jacket","left_arm","right_arm","left_sleeve","right_sleeve","left_leg","right_leg","left_pants","right_pants"] : nil
                try append(mesh(appearance.layer,appearance.texture,only: body),offset: position)
            }
            if visible,kind == "sheep", (entity.data["Sheared"]?.number ?? 0) == 0 {
                let color = max(0,min(15,entity.data["Color"]?.integer ?? 0))
                try append(mesh("SHEEP_FUR","entity/sheep/sheep_fur",tint: BlockObjectDetails.dyes[color]),offset: position)
            }
            let armorParts: [Set<String>] = [["left_leg","right_leg"],["body","left_leg","right_leg"],["body","left_arm","right_arm"],["head","hat"]]
            for (slot,item) in equipment.armor.prefix(4).enumerated() {
                guard let id = item["id"]?.text,id != "minecraft:air" else { continue }
                let material = id.minecraftPath.split(separator: "_").first.map(String.init) ?? ""
                let texture = "models/armor/"+(material == "golden" ? "gold" : material)+"_layer_"+(slot == 1 ? "2" : "1")
                let layer = appearance.layer+(slot == 1 ? "_INNER_ARMOR" : "_OUTER_ARMOR")
                guard library.parts[layer] != nil,library.atlas.tiles[texture] != nil else { approximate.insert("Equipment: "+id); continue }
                let color = item["components"]?["minecraft:dyed_color"]?["rgb"]?.integer ?? item["tag"]?["display"]?["color"]?.integer
                let tint = material == "leather" ? MaterialLibrary.linearTint(Self.rgb(color ?? 10511680)) : 0xffffffff
                try append(mesh(layer,texture,tint: tint,only: armorParts[slot]),offset: position)
                if material == "leather" { try append(mesh(layer,texture+"_overlay",only: armorParts[slot]),offset: position) }
                if let trim = item["components"]?["minecraft:trim"] ?? item["tag"]?["Trim"] {
                    guard let patternName = trim["pattern"]?.text ?? trim["pattern"]?["asset_id"]?.text,
                          let materialName = trim["material"]?.text ?? trim["material"]?["asset_name"]?.text else {
                        approximate.insert("Armor trim: "+id); continue
                    }
                    let pattern = ResourceIdentifier(patternName),trimMaterial = ResourceIdentifier(materialName)
                    guard pattern.namespace == "minecraft",trimMaterial.namespace == "minecraft",!pattern.path.isEmpty,!trimMaterial.path.isEmpty else {
                        approximate.insert("Armor trim: "+id+" ("+patternName+", "+materialName+")"); continue
                    }
                    let base = "trims/models/armor/"+pattern.path+(slot == 1 ? "_leggings" : "")+"_"+trimMaterial.path
                    let darker = trimMaterial.path == (material == "golden" ? "gold" : material) && library.atlas.tiles[base+"_darker"] != nil
                    let trimTexture = base+(darker ? "_darker" : "")
                    if library.atlas.tiles[trimTexture] != nil { try append(mesh(layer,trimTexture,only: armorParts[slot]),offset: position) }
                    else { approximate.insert("Armor trim: "+id) }
                }
            }
            if (kind == "pig" || kind == "strider"),entity.data["Saddle"]?.integer == 1 {
                try append(mesh(kind.uppercased()+"_SADDLE","entity/"+kind+"/"+kind+"_saddle"),offset: position)
            }
            if (kind == "cat" || kind == "wolf"),entity.data["Owner"] != nil {
                let color = max(0,min(15,entity.data["CollarColor"]?.integer ?? 14))
                try append(mesh(kind == "cat" ? "CAT_COLLAR" : appearance.layer,"entity/"+kind+"/"+kind+"_collar",tint: BlockObjectDetails.dyes[color]),offset: position)
            }
            if kind != "armor_stand" || entity.data["ShowArms"]?.integer == 1 {
                for (slot,item) in equipment.hands.prefix(2).enumerated() where item["id"]?.text != nil && item["id"]?.text != "minecraft:air" {
                    let left = slot == 0 ? entity.data["LeftHanded"]?.integer == 1 : entity.data["LeftHanded"]?.integer != 1
                    let arm = left ? "left_arm" : "right_arm"
                    guard let root = library.parts[appearance.layer+(appearance.exactBaby ? "_BABY" : "")],let anchor = ArticulatedModel.anchor(root,name: arm,data: entity.data),
                          let parts = EntityItems(library: library,materials: materials).stack(item) else { approximate.insert("Held item: "+(item["id"]?.text ?? entity.id)); continue }
                    let motion = animate ? motionIndex(ArticulatedModel.motion(root,name: arm,data: entity.data)) : 0
                    let held = parts.map { quad in
                        ObjectQuad(points: quad.points.map { vertex in
                            let p = anchor*SIMD4(vertex.x*8,10-vertex.y*8,vertex.z*8,1)
                            let x = -p.x/16*scale,z = p.z/16*scale
                            return SIMD3(c*x-s*z,(baseline-p.y)/16*scale,s*x+c*z)
                        },uv: [quad.geometry.uv0,quad.geometry.uv1,quad.geometry.uv2,quad.geometry.uv3],tint: quad.material.x).motion(motion)
                    }
                    try append(held,offset: position)
                }
            }
        }
        if entityBudgetReached {
            packet.issues.insert("Entity geometry budget: showing \(entityRanges.count) of \(column.entities.count) saved entities in chunk \(column.address.x), \(column.address.z). All records remain available for inspection and editing.")
        }
        packet.objects = quads; packet.entityRanges = entityRanges; packet.approximateStates = approximate
        packet.motions = motions
        if !quads.isEmpty {
            let ys = quads.flatMap { $0.points.map(\.y) }
            packet.minimumY = min(packet.minimumY,Int(floor(ys.min()!)))
            packet.maximumY = max(packet.maximumY,Int(ceil(ys.max()!))+1)
        }
        return packet
    }

    private static func rgb(_ value: Int) -> UInt32 {
        let n = UInt32(truncatingIfNeeded: value)
        return ((n >> 16) & 255) | (n & 0xff00) | ((n & 255) << 16) | 0xff000000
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
    package init(library: ObjectModels, materials: MaterialLibrary? = nil) {
        self.library = library
        self.materials = materials
    }
}
