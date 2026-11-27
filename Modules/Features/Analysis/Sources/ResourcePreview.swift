import Assets
import Document
import Formats
import Foundation
import Meshing
import Minecraft
import Voxel
import WorldModel

package enum ResourcePreview {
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

    package static func requiresInstance(_ id: String) -> Bool {
        ["minecraft:item", "minecraft:ominous_item_spawner"].contains(id)
    }

    package static func prototype(_ id: String, kind: IndividualKind, materials: MaterialLibrary, dataVersion: Int) throws -> BlockClipboard {
        try IndividualTemplate.create(kind: kind, identifier: id, dataVersion: dataVersion, catalog: materials.blockCatalog)
            .clipboard(catalog: materials.blockCatalog)
    }

    package static func catalog(_ id: String, kind: String?, materials: MaterialLibrary, dataVersion: Int, models: Bool = false) throws -> RasterImage? {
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
        guard let mesh = try mesh(id, kind: kind, materials: materials, dataVersion: dataVersion), !mesh.faces.isEmpty else { return nil }
        return try OrthographicRaster.thumbnail(mesh, materials: materials, side: 64, yaw: 0.64, fit: true)
    }

    package static func entity(_ entity: WorldEntity, materials: MaterialLibrary) throws -> RasterImage? {
        guard let models = materials.objects else { return nil }
        if requiresInstance(entity.id), let id = (entity.data["Item"] ?? entity.data["item"])?["id"]?.text {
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

    package static func mesh(_ id: String, kind: String?, materials: MaterialLibrary, dataVersion: Int, check: @Sendable () throws -> Void = {}) throws
        -> SurfaceMesh?
    {
        try check()
        guard kind != "effect", kind != "player", typeSymbol(id, kind: kind) == nil else { return nil }
        if kind == "entity", requiresInstance(id) { return nil }
        if kind == "entity", id == "minecraft:player" {
            let data: NBT = .compound(["id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])
            let entity = WorldEntity(id: id, position: .zero, yaw: 0, data: data)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials, check: check)
            return mesh.limitations.contains(MeshApproximation.entity(id)) ? nil : mesh
        }
        if kind == "item", try materials.blockCatalog.get().blocks[id] == nil {
            guard let models = materials.objects,
                let quads = EntityItems(library: models, materials: materials).stack(.compound(["id": .string(id)])), !quads.isEmpty
            else { return nil }
            return SurfaceMesh(faces: quads.map { SurfaceMesh.unpack($0, offset: .zero) }, limitations: [])
        }
        let kind: IndividualKind = kind == "entity" ? .entity : .block
        let value = try prototype(id, kind: kind, materials: materials, dataVersion: dataVersion)
        let mesh = try SurfaceMesh.build(value, materials: materials, check: check)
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
        guard materials.objects?.itemVisuals[id] == nil, let definition = try materials.blockCatalog.get().blocks[id] else { return nil }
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

    package static func model(
        _ id: String, kind: String?, materials: MaterialLibrary, dataVersion: Int, check: @Sendable () throws -> Void = {}
    ) throws -> SelectionModel? {
        guard let mesh = try mesh(id, kind: kind, materials: materials, dataVersion: dataVersion, check: check), !mesh.faces.isEmpty else { return nil }
        guard mesh.faces.count <= 4096 else { throw WorldError.invalid("The resource model exceeds 4,096 faces") }
        return try SelectionModel.build(mesh, materials: materials, check: check)
    }

    package static func frames(
        _ identifier: String, kind: String?, materials: MaterialLibrary, dataVersion: Int, count: Int, side: Int,
        entity: WorldEntity? = nil, iconOnly: Bool = false, check: @Sendable () throws -> Void = {}
    ) throws -> (images: [RasterImage], model: Bool, problem: String?) {
        try check()
        guard (1...72).contains(count), (32...256).contains(side) else { throw WorldError.invalid("Invalid preview frame count or size") }
        if entity == nil,
            kind == "effect" || typeSymbol(identifier, kind: kind) != nil
                || kind == "entity" && requiresInstance(identifier)
        {
            return (try catalog(identifier, kind: kind, materials: materials, dataVersion: dataVersion).map { [$0] } ?? [], false, nil)
        }
        if iconOnly, kind == "entity", let objects = materials.objects {
            let selected =
                try entity
                ?? WorldEntity.read(
                    .list(
                        type: 10,
                        prototype(identifier, kind: .entity, materials: materials, dataVersion: dataVersion).entities
                            ?? [])
                ).first
            if let selected, let icon = EntityIcons.icon(selected, models: objects) {
                return ([RasterImage(width: icon.width, height: icon.height, pixels: icon.pixels)], false, nil)
            }
        }
        let effect: EntityEffect?
        if let entity {
            effect = try EntityEffect.read(entity)
        } else if EntityEffect.supports(identifier) {
            let value = try prototype(identifier, kind: .entity, materials: materials, dataVersion: dataVersion)
            effect = try WorldEntity.read(.list(type: 10, value.entities ?? [])).first.flatMap { try EntityEffect.read($0) }
        } else {
            effect = nil
        }
        let mesh =
            effect == nil
            ? try entity.map { try SurfaceMesh.build(entity: EntityTransform.aligned($0), materials: materials, check: check) }
                ?? Self.mesh(identifier, kind: kind, materials: materials, dataVersion: dataVersion, check: check) : nil
        guard (mesh?.faces.count ?? 0) <= 4096 else { throw WorldError.invalid("The preview exceeds its limit of 4,096 faces") }
        guard effect != nil || mesh?.faces.isEmpty == false else { return ([], false, nil) }
        let images = try (0..<count).map { frame in
            try check()
            let yaw = (kind == "entity" ? Float.pi : 0) + Float(0.64) + Float(frame) * 2 * Float.pi / Float(count)
            if let effect { return EffectThumbnail.image(effect, yaw: yaw) }
            return try OrthographicRaster.thumbnail(mesh!, materials: materials, side: side, yaw: yaw, fit: count == 1)
        }
        try check()
        return (OrthographicRaster.fitted(images), true, mesh?.limitations.isEmpty == false ? mesh?.limitations.joined(separator: "\n") : nil)
    }
}
