import Assets
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import WorldModel

package enum InventoryItemIcon {
    package static func typeSymbol(_ id: String, kind: String?) -> String? {
        if kind == "block", id == "minecraft:moving_piston" { return "minecraft:piston" }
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

    package static func placeholder(_ id: String?, kind: String?) -> String? {
        guard kind == "entity" else { return nil }
        switch id {
        case "minecraft:item": return "square.stack.3d.up"
        case "minecraft:ominous_item_spawner": return "sparkles"
        default: return nil
        }
    }

    package static func catalog(_ id: String, kind: String?, materials: MaterialLibrary, models: Bool = false) throws -> RasterImage? {
        let kinds = materials.guide?.entry(id)?.kinds ?? []
        let kind =
            kind == "worldEffect"
            ? "entity"
            : kind
                ?? (kinds.contains("block")
                    ? "block" : kinds.contains("item") ? "item" : kinds.contains("entity") ? "entity" : kinds.contains("effect") ? "effect" : "item")
        if let symbol = typeSymbol(id, kind: kind) { return try image(symbol, materials: materials) }
        if kind == "effect", let atlas = materials.objects?.atlas {
            let resource = ResourceIdentifier(id)
            let prefix = resource.namespace == "minecraft" ? "" : resource.namespace + ":"
            if let icon = atlas.icon(prefix + "mob_effect/" + resource.path) ?? atlas.icon(prefix + "gui/sprites/mob_effect/" + resource.path) {
                return RasterImage(width: icon.width, height: icon.height, pixels: icon.pixels)
            }
            return nil
        }
        if kind == "entity" {
            let node: NBT = .compound(["id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
            guard let entity = try WorldEntity.read(.list(type: 10, [node])).first else { return nil }
            if let effect = try EntityEffect.read(entity) { return EffectThumbnail.image(effect) }
            if !models { return try self.entity(entity, materials: materials) }
        }
        if !models {
            let visualID = materials.creativeCatalog?.blockItems?[id] ?? id
            let blockModelOnly = kind == "block" && materials.objects?.itemVisuals[visualID] == nil
            if !blockModelOnly, let image = try image(id, materials: materials) { return image }
            guard kind == "block", materials.guide?.entry(id)?.kinds.contains("block") == true else { return nil }
        }
        guard let mesh = try mesh(id, kind: kind, materials: materials), !mesh.faces.isEmpty else { return nil }
        return try OrthographicRaster.thumbnail(mesh, materials: materials, side: 64, yaw: 0.64, fit: true)
    }

    package static func entity(_ entity: WorldEntity, materials: MaterialLibrary) throws -> RasterImage? {
        guard let models = materials.objects else { return nil }
        if ["minecraft:item", "minecraft:ominous_item_spawner"].contains(entity.id), let id = (entity.data["Item"] ?? entity.data["item"])?["id"]?.text {
            return try image(id, materials: materials)
        }
        if let icon = EntityIcons.icon(entity, models: models) { return RasterImage(width: icon.width, height: icon.height, pixels: icon.pixels) }
        if let effect = try EntityEffect.read(entity) { return EffectThumbnail.image(effect) }
        let mesh = try SurfaceMesh.build(entity: EntityTransform.aligned(entity), materials: materials)
        guard !mesh.faces.isEmpty, !mesh.limitations.contains(MeshApproximation.entity(entity.id)) else {
            return try typeSymbol(entity.id, kind: "entity").flatMap { try image($0, materials: materials) }
        }
        return try OrthographicRaster.thumbnail(mesh, materials: materials, side: 64, yaw: .pi + 0.64, fit: true)
    }

    package static func mesh(_ id: String, kind: String?, materials: MaterialLibrary) throws -> SurfaceMesh? {
        guard kind != "effect", kind != "player", typeSymbol(id, kind: kind) == nil else { return nil }
        if kind == "entity", placeholder(id, kind: kind) != nil { return nil }
        if kind == "entity", id == "minecraft:player" {
            let data: NBT = .compound(["id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
            let entity = WorldEntity(id: id, position: .zero, yaw: 0, data: data)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            return mesh.limitations.contains(MeshApproximation.entity(id)) ? nil : mesh
        }
        if kind == "item", try BlockCatalog.shared.get().blocks[id] == nil {
            guard let models = materials.objects,
                let quads = EntityItems(library: models, materials: materials).stack(.compound(["id": .string(id)])), !quads.isEmpty
            else { return nil }
            return SurfaceMesh(faces: quads.map { SurfaceMesh.unpack($0, offset: .zero) }, limitations: [])
        }
        let kind: IndividualKind = kind == "entity" ? .entity : .block
        let value = try IndividualTemplate.create(kind: kind, identifier: id, dataVersion: MinecraftTarget.dataVersion).clipboard()
        let mesh = try SurfaceMesh.build(value, materials: materials)
        return kind == .entity && mesh.limitations.contains(MeshApproximation.entity(id)) ? nil : mesh
    }

    package static func image(_ id: String, materials: MaterialLibrary) throws -> RasterImage? {
        let resource = ResourceIdentifier(id)
        let visualID = materials.creativeCatalog?.blockItems?[resource.identifier] ?? resource.identifier
        let special: SurfaceMesh?
        if let models = materials.objects, models.itemVisuals[visualID]?.contains(where: \.special) == true,
            let quads = EntityItems(library: models, materials: materials).stack(.compound(["id": .string(visualID)])), !quads.isEmpty
        {
            let head = resource.namespace == "minecraft" && (resource.path.hasSuffix("_head") || resource.path.hasSuffix("_skull"))
            special = SurfaceMesh(
                faces: quads.map {
                    let item = $0.translated(SIMD3(0.5, 0, 0.5))
                    return SurfaceMesh.unpack(head ? item.rotated(degrees: 180) : item, offset: .zero)
                }, limitations: [])
        } else {
            special = nil
        }
        if let image = try ItemGUIRaster.image(visualID, materials: materials, special: special) { return image }
        let texture = (resource.namespace == "minecraft" ? "" : resource.namespace + ":") + "item/" + resource.path
        if materials.objects?.itemVisuals[id] == nil, let image = materials.objects?.atlas.icon(texture) {
            return RasterImage(width: image.width, height: image.height, pixels: image.pixels)
        }
        guard materials.objects?.itemVisuals[id] == nil, let definition = try BlockCatalog.shared.get().blocks[id] else { return nil }
        let state = BlockState(name: id, properties: definition.defaults)
        let material = materials.material(state)
        let layer = Int(material.faces[3])
        guard materials.textures.indices.contains(layer), layer != 0 else { return nil }
        var pixels = materials.textures[layer].rgba
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for c in 0..<3 {
                let tint = Float((material.tint >> (c * 8)) & 255) / 255
                pixels[i + c] = UInt8(clamping: Int((Float(pixels[i + c]) * pow(tint, 1 / 2.2)).rounded()))
            }
        }
        return RasterImage(width: 16, height: 16, pixels: pixels)
    }
}
