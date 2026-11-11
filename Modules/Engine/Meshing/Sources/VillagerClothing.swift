import Assets
import Minecraft
import WorldModel

package struct VillagerClothing {
    package struct Layer {
        package let texture: String
        package var hidesHead = false
    }
    package let layers: [Layer]
    package let issues: [String]

    package init?(_ entity: WorldEntity, models: ObjectModels) {
        guard ["minecraft:villager", "minecraft:zombie_villager"].contains(entity.id) else { return nil }
        let data = entity.data["VillagerData"] ?? .compound([:])
        let prefix = "entity/" + entity.id.minecraftPath + "/"
        guard case .compound = data else {
            layers = []
            issues = ["Villager clothing unavailable: invalid VillagerData on " + entity.id]
            return
        }
        var layers: [Layer] = []
        var issues: [String] = []
        func identifier(_ key: String, fallback: String) -> String? {
            guard let value = data[key] else { return fallback }
            guard let text = value.text else {
                issues.append("Villager clothing unavailable: invalid " + key + " on " + entity.id)
                return nil
            }
            return ResourceIdentifier(text).identifier
        }
        func texture(_ category: String, _ identifier: String?) -> String? {
            guard let identifier else { return nil }
            let resource = ResourceIdentifier(identifier)
            guard resource.namespace == "minecraft" else {
                issues.append("Villager clothing unavailable: " + identifier + " on " + entity.id)
                return nil
            }
            return prefix + category + "/" + resource.path
        }
        func append(_ texture: String, hidesHead: Bool = false) {
            guard models.atlas.tiles[texture] != nil else {
                issues.append("Villager clothing texture unavailable: " + texture)
                return
            }
            layers.append(Layer(texture: texture, hidesHead: hidesHead))
        }
        let biome = texture("type", identifier("type", fallback: "minecraft:plains"))
        let professionID = identifier("profession", fallback: "minecraft:none")
        let profession = professionID == "minecraft:none" ? nil : texture("profession", professionID)
        let biomeHat = biome.flatMap { models.villagerHats[$0] } ?? .none
        let professionHat = profession.flatMap { models.villagerHats[$0] } ?? .none
        if let biome { append(biome, hidesHead: professionHat == .full || professionHat == .partial && biomeHat == .full) }
        let baby = (entity.data["Age"]?.number ?? 0) < 0 || entity.data["IsBaby"]?.integer == 1
        if !baby, let profession {
            append(profession)
            if professionID != "minecraft:nitwit" {
                if let value = data["level"], value.integer == nil {
                    issues.append("Villager clothing unavailable: invalid level on " + entity.id)
                } else {
                    let level = max(1, min(5, data["level"]?.integer ?? 1))
                    append(prefix + "profession_level/" + ["stone", "iron", "gold", "emerald", "diamond"][level - 1])
                }
            }
        }
        self.layers = layers
        self.issues = issues
    }
}
