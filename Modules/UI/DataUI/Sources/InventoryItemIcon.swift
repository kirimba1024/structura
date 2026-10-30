import Meshing
import Minecraft
import Formats
import Assets
import WorldModel
import Document
import Foundation

package enum InventoryItemIcon {
    package static func typeSymbol(_ id: String,kind: String?) -> String? {
        guard kind == "entity" else { return nil }
        switch id {
        case "minecraft:block_display": return "minecraft:structure_block"
        case "minecraft:item_display": return "minecraft:item_frame"
        case "minecraft:text_display": return "minecraft:oak_sign"
        case "minecraft:interaction": return "minecraft:structure_void"
        case "minecraft:marker": return "minecraft:barrier"
        default: return nil
        }
    }

    package static func catalog(_ id: String,kind: String?,materials: MaterialLibrary,models: Bool = false) throws -> RasterImage? {
        if let symbol = typeSymbol(id,kind: kind) { return try image(symbol,materials: materials) }
        if kind == "effect",let atlas = materials.objects?.atlas {
            let resource = ResourceIdentifier(id),prefix = resource.namespace == "minecraft" ? "" : resource.namespace+":"
            if let icon = atlas.icon(prefix+"mob_effect/"+resource.path) ?? atlas.icon(prefix+"gui/sprites/mob_effect/"+resource.path) {
                return RasterImage(width: icon.width,height: icon.height,pixels: icon.pixels)
            }
            return nil
        }
        if kind == "entity",EntityEffect.supports(id),let entity = try? IndividualTemplate.create(kind: .entity,identifier: id,dataVersion: MinecraftTarget.dataVersion).clipboard().entities?.first,
           let world = try WorldEntity.read(.list(type: 10,[entity])).first,let effect = try EntityEffect.read(world) {
            return EffectThumbnail.image(effect)
        }
        if !models {
            if let image = try image(id,materials: materials) { return image }
            guard kind == "block",materials.guide?.entry(id)?.kinds.contains("block") == true else { return nil }
        }
        guard let mesh = try mesh(id,kind: kind,materials: materials),!mesh.faces.isEmpty else { return try image(id,materials: materials) }
        return try OrthographicRaster.thumbnail(mesh,materials: materials,side: 64,yaw: 0.64)
    }

    package static func mesh(_ id: String,kind: String?,materials: MaterialLibrary) throws -> SurfaceMesh? {
        guard kind != "effect",kind != "player",typeSymbol(id,kind: kind) == nil else { return nil }
        if kind == "item",try BlockCatalog.shared.get().blocks[id] == nil {
            guard let models = materials.objects,
                  let quads = EntityItems(library: models,materials: materials).stack(.compound(["id":.string(id)])),!quads.isEmpty else { return nil }
            return SurfaceMesh(faces: quads.map { SurfaceMesh.unpack($0,offset: .zero) },limitations: [])
        }
        let kind: IndividualKind = kind == "entity" ? .entity : .block
        let value = try IndividualTemplate.create(kind: kind,identifier: id,dataVersion: MinecraftTarget.dataVersion).clipboard()
        let mesh = try SurfaceMesh.build(value,materials: materials)
        return kind == .entity && mesh.limitations.contains(MeshApproximation.entity(id)) ? nil : mesh
    }

    package static func image(_ id: String,materials: MaterialLibrary) throws -> RasterImage? {
        let resource = ResourceIdentifier(id)
        if let models = materials.objects,models.icons[resource.identifier] != nil || resource.namespace == "minecraft" && models.creatures[resource.path] != nil {
            let node: NBT = .compound(["id":.string(id),"Pos":.list(type: 6,[.double(0),.double(0),.double(0)])])
            if let entity = try WorldEntity.read(.list(type: 10,[node])).first,let icon = EntityIcons.icon(entity,models: models) {
                return RasterImage(width: icon.width,height: icon.height,pixels: icon.pixels)
            }
        }
        let visualID = materials.creativeCatalog?.blockItems?[resource.identifier] ?? resource.identifier
        let special: SurfaceMesh?
        if let models = materials.objects,models.itemVisuals[visualID]?.contains(where: \.special) == true,
           let quads = EntityItems(library: models,materials: materials).stack(.compound(["id":.string(visualID)])),!quads.isEmpty {
            let head = resource.namespace == "minecraft" && (resource.path.hasSuffix("_head") || resource.path.hasSuffix("_skull"))
            special = SurfaceMesh(faces: quads.map {
                let item = $0.translated(SIMD3(0.5,0,0.5))
                return SurfaceMesh.unpack(head ? item.rotated(degrees: 180) : item,offset: .zero)
            },limitations: [])
        } else { special = nil }
        if let image = try ItemGUIRaster.image(visualID,materials: materials,special: special) { return image }
        if let atlas = materials.objects?.atlas {
            let prefix = resource.namespace == "minecraft" ? "" : resource.namespace+":"
            if let icon = atlas.icon(prefix+"mob_effect/"+resource.path) ?? atlas.icon(prefix+"gui/sprites/mob_effect/"+resource.path) {
                return RasterImage(width: icon.width,height: icon.height,pixels: icon.pixels)
            }
        }
        let texture = (resource.namespace == "minecraft" ? "" : resource.namespace+":")+"item/"+resource.path
        if materials.objects?.itemVisuals[id] == nil,let image = materials.objects?.atlas.icon(texture) {
            return RasterImage(width: image.width,height: image.height,pixels: image.pixels)
        }
        guard materials.objects?.itemVisuals[id] == nil,let definition = try BlockCatalog.shared.get().blocks[id] else { return nil }
        let state = BlockState(name: id,properties: definition.defaults)
        let material = materials.material(state),layer = Int(material.faces[3])
        guard materials.textures.indices.contains(layer),layer != 0 else { return nil }
        var pixels = materials.textures[layer].rgba
        for i in stride(from: 0,to: pixels.count,by: 4) {
            for c in 0..<3 {
                let tint = Float((material.tint >> (c*8))&255)/255
                pixels[i+c] = UInt8(clamping: Int((Float(pixels[i+c])*pow(tint,1/2.2)).rounded()))
            }
        }
        return RasterImage(width: 16,height: 16,pixels: pixels)
    }
}
