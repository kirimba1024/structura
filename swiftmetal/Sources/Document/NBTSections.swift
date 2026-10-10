import Foundation

struct NBTSection: Identifiable,Hashable,Sendable {
    let title: String
    let paths: [[NBTPath.Component]]
    var id: String { title+paths.map { NBTOutline.row(.compound([:]),path: $0).pathText }.joined(separator: "|") }
}

enum NBTSections {
    private static let groups: [(String,[String])] = [
        ("Equipment",["equipment","ArmorItems","HandItems","ArmorItem","SaddleItem","body_armor_item","drop_chances","ArmorDropChances","HandDropChances"]),
        ("Item components",["components","tag"]),
        ("Enchantments",["Enchantments","StoredEnchantments","ench","minecraft:enchantments","minecraft:stored_enchantments"]),
        ("Text & books",["front_text","back_text","Text1","Text2","Text3","Text4","GlowingText","is_waxed","CustomName","Name","Lore","pages","title","author","minecraft:custom_name","minecraft:item_name","minecraft:lore","minecraft:written_book_content","minecraft:writable_book_content"]),
        ("Appearance",["Variant","variant","Color","color","Pattern","SkullOwner","profile","hidden_layers","minecraft:dyed_color","minecraft:trim","minecraft:profile","minecraft:custom_model_data","minecraft:item_model"]),
        ("Attributes",["Attributes","attributes","AttributeModifiers","minecraft:attribute_modifiers"]),
        ("Effects",["ActiveEffects","active_effects","Effects","effects","CustomPotionEffects","Potion","minecraft:potion_contents"]),
        ("Trades",["Offers","VillagerData","Xp"]),
        ("Spawner",["SpawnData","SpawnPotentials","Delay","MinSpawnDelay","MaxSpawnDelay","SpawnCount","MaxNearbyEntities","RequiredPlayerRange","SpawnRange","normal_config","ominous_config","spawn_data"]),
        ("Display",["transformation","billboard","brightness","block_state","item","item_display","text","line_width","text_opacity","background","view_range","shadow_radius","shadow_strength","width","height","response"]),
        ("Loot",["LootTable","LootTableSeed","DeathLootTable","DeathLootTableSeed","minecraft:container_loot"]),
        ("Pose",["Pose","pose","Rotation","Small","ShowArms","NoBasePlate","Marker","Invisible"]),
        ("Passengers",["Passengers"])
    ]

    static func read(_ root: NBT,entities: Bool,check: () throws -> Void = {}) throws -> [NBTSection] {
        var result: [NBTSection] = []
        func visit(_ node: NBT,path: [NBTPath.Component],owner: String) throws {
            try check()
            for (title,keys) in groups {
                if title == "Display",!["block_display","item_display","text_display","interaction"].contains(node["id"]?.text?.minecraftPath ?? "") { continue }
                if title == "Trades",node["Offers"] == nil,node["VillagerData"] == nil { continue }
                let paths = keys.filter { node[$0] != nil }.map { path+[.key($0)] }
                if !paths.isEmpty { result.append(NBTSection(title: title+owner,paths: paths)) }
            }
            for key in ["Item","item","components","tag","display"] where node[key] != nil {
                guard path.count < 8 else { continue }
                try visit(node[key]!,path: path+[.key(key)],owner: owner)
            }
        }
        if entities {
            let nodes = root["Entities"]?.items ?? []
            for (index,node) in nodes.prefix(64).enumerated() {
                try visit(node,path: [.key("Entities"),.index(index)],owner: nodes.count > 1 ? " · #\(index+1)" : "")
            }
        } else { try visit(root,path: [],owner: "") }
        var merged: [NBTSection] = []
        for section in result {
            if let index = merged.firstIndex(where: { $0.title == section.title }) {
                merged[index] = NBTSection(title: section.title,paths: merged[index].paths+section.paths)
            } else { merged.append(section) }
        }
        return merged
    }
}
