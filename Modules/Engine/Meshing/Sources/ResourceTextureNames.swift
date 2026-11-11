import Assets
import Formats
import Minecraft
import WorldModel

package enum ResourceTextureNames {
    package static func block(_ state: BlockState, materials: MaterialLibrary) throws -> Set<String> {
        let catalog = try materials.blockCatalog.get()
        let state = LegacyBlockContext.displayState(state) ?? state
        let resolved: BlockState
        if let definition = catalog.blocks[state.name] {
            resolved = BlockState(name: state.name, properties: definition.defaults.merging(state.properties) { _, explicit in explicit })
        } else {
            resolved = state
        }
        let faces = materials.models?.groups(for: resolved)?.flatMap { $0.choices.flatMap { $0.model.faces } } ?? []
        let layers = faces.isEmpty ? materials.material(resolved).faces.map(Int.init) : faces.map { Int($0.texture) }
        var names = Set(
            layers.flatMap { layer -> [String] in
                guard materials.textures.indices.contains(layer), materials.textures[layer].name != "missing" else { return [] }
                let name = materials.textures[layer].name
                if name == PortalResources.textureName || name == PortalResources.gatewayTextureName {
                    return materials.portals.map { Array($0.originalTextureNames) } ?? []
                }
                let id = ResourceIdentifier(name)
                return [id.namespace + ":block/" + id.path]
            })
        if let objects = materials.objects, let faces = objects.blocks[state.name.minecraftPath]?[objects.key(resolved)] {
            names.formUnion(faces.map(\.texture))
        }
        return names
    }

    package static func entity(_ entity: WorldEntity, materials: MaterialLibrary) -> Set<String> {
        if entity.id == "minecraft:item" { return item(entity.referenceIdentifier, materials: materials) }
        guard let models = materials.objects, let appearance = EntityAppearance(entity, models: models) else { return [] }
        return Set([appearance.texture] + (VillagerClothing(entity, models: models)?.layers.map(\.texture) ?? []))
    }

    package static func item(_ identifier: String, materials: MaterialLibrary) -> Set<String> {
        Set(materials.objects?.itemTextures[identifier] ?? [])
    }
}
