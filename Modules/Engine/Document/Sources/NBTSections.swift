import Foundation
import Minecraft
import Voxel
import WorldModel

package struct NBTSection: Identifiable, Hashable, Sendable {
    package enum Kind: String, Hashable, Sendable {
        case equipment, itemComponents, enchantments, text, appearance, attributes, effects, trades, spawner, display, loot, pose, passengers

        package var title: String {
            switch self {
            case .equipment: "Equipment"
            case .itemComponents: "Item components"
            case .enchantments: "Enchantments"
            case .text: "Text & books"
            case .appearance: "Appearance"
            case .attributes: "Attributes"
            case .effects: "Effects"
            case .trades: "Trades"
            case .spawner: "Spawner"
            case .display: "Display"
            case .loot: "Loot"
            case .pose: "Pose"
            case .passengers: "Passengers"
            }
        }
    }

    package let kind: Kind
    package let entityIndex: Int?
    package let showsEntityIndex: Bool
    package var paths: [[NBTPath.Component]]
    package var title: String { kind.title + (showsEntityIndex ? entityIndex.map { " · #\($0+1)" } ?? "" : "") }
    package var id: String { kind.rawValue + ":" + (entityIndex.map(String.init) ?? "root") }
    package init(kind: Kind, entityIndex: Int?, showsEntityIndex: Bool, paths: [[NBTPath.Component]]) {
        self.kind = kind
        self.entityIndex = entityIndex
        self.showsEntityIndex = showsEntityIndex
        self.paths = paths
    }
}

package enum NBTSections {
    private static let groups: [(NBTSection.Kind, [String])] = [
        (
            .equipment,
            ["equipment", "ArmorItems", "HandItems", "ArmorItem", "SaddleItem", "body_armor_item", "drop_chances", "ArmorDropChances", "HandDropChances"]
        ),
        (.itemComponents, ["components", "tag"]),
        (.enchantments, ["Enchantments", "StoredEnchantments", "ench", "minecraft:enchantments", "minecraft:stored_enchantments"]),
        (
            .text,
            [
                "front_text", "back_text", "Text1", "Text2", "Text3", "Text4", "GlowingText", "is_waxed", "CustomName", "Name", "Lore", "pages", "title",
                "author", "minecraft:custom_name", "minecraft:item_name", "minecraft:lore", "minecraft:written_book_content", "minecraft:writable_book_content",
            ]
        ),
        (
            .appearance,
            [
                "Variant", "variant", "Color", "color", "Pattern", "SkullOwner", "profile", "hidden_layers", "minecraft:dyed_color", "minecraft:trim",
                "minecraft:profile", "minecraft:custom_model_data", "minecraft:item_model",
            ]
        ),
        (.attributes, ["Attributes", "attributes", "AttributeModifiers", "minecraft:attribute_modifiers"]),
        (.effects, ["ActiveEffects", "active_effects", "Effects", "effects", "CustomPotionEffects", "Potion", "minecraft:potion_contents"]),
        (.trades, ["Offers", "VillagerData", "Xp"]),
        (
            .spawner,
            [
                "SpawnData", "SpawnPotentials", "Delay", "MinSpawnDelay", "MaxSpawnDelay", "SpawnCount", "MaxNearbyEntities", "RequiredPlayerRange",
                "SpawnRange", "normal_config", "ominous_config", "spawn_data",
            ]
        ),
        (
            .display,
            [
                "transformation", "billboard", "brightness", "block_state", "item", "item_display", "text", "line_width", "text_opacity", "background",
                "view_range", "shadow_radius", "shadow_strength", "width", "height", "response",
            ]
        ),
        (.loot, ["LootTable", "LootTableSeed", "DeathLootTable", "DeathLootTableSeed", "minecraft:container_loot"]),
        (.pose, ["Pose", "pose", "Rotation", "Small", "ShowArms", "NoBasePlate", "Marker", "Invisible"]),
        (.passengers, ["Passengers"]),
    ]

    package static func read(_ root: NBT, entities: Bool, check: () throws -> Void = {}) throws -> [NBTSection] {
        var result: [NBTSection] = []
        let nodes = entities ? root["Entities"]?.items ?? [] : []
        func visit(_ node: NBT, path: [NBTPath.Component], entityIndex: Int?) throws {
            try check()
            for (kind, keys) in groups {
                if kind == .display, !["block_display", "item_display", "text_display", "interaction"].contains(node["id"]?.text?.minecraftPath ?? "") {
                    continue
                }
                if kind == .trades, node["Offers"] == nil, node["VillagerData"] == nil { continue }
                let paths = keys.filter { node[$0] != nil }.map { path + [.key($0)] }
                if !paths.isEmpty { result.append(NBTSection(kind: kind, entityIndex: entityIndex, showsEntityIndex: nodes.count > 1, paths: paths)) }
            }
            for key in ["Item", "item", "components", "tag", "display"] where node[key] != nil {
                guard path.count < 8 else { continue }
                try visit(node[key]!, path: path + [.key(key)], entityIndex: entityIndex)
            }
        }
        if entities {
            for (index, node) in nodes.prefix(64).enumerated() {
                try visit(node, path: [.key("Entities"), .index(index)], entityIndex: index)
            }
        } else {
            try visit(root, path: [], entityIndex: nil)
        }
        var merged: [NBTSection] = []
        for section in result {
            if let index = merged.firstIndex(where: { $0.id == section.id }) {
                merged[index].paths += section.paths
            } else {
                merged.append(section)
            }
        }
        return merged
    }
}
