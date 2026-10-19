import Foundation
import WorldModel

package enum ResourceKnowledge {
    package struct Fact: Codable,Sendable {
        package let title: String
        package let text: String
        package init(title: String,text: String) { self.title = title; self.text = text }
    }
    struct Article: Decodable {
        let summary: String
        let facts: [Fact]
        let source: URL
    }
    package struct EntityFacts {
        package let facts: [Fact]
        package let health: Double?
        package let maximumHealth: Double?
    }

    package static func entity(_ entity: WorldEntity) -> EntityFacts {
        let data = entity.data
        let health = (data["Health"] ?? data["health"])?.number.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        var maximum: Double?
        if case .list(_,let attributes)? = data["attributes"] ?? data["Attributes"] {
            for attribute in attributes {
                let name = (attribute["id"] ?? attribute["Name"])?.text ?? ""
                if name.hasSuffix("max_health"),let value = (attribute["base"] ?? attribute["Base"])?.number,value.isFinite,value > 0 { maximum = value }
            }
        }
        var facts: [Fact] = []
        if let health {
            let text = String(format: "%g",health)+(maximum.map { String(format: " / %g",$0) } ?? "")+" health points · "+String(format: "%g",health/2)+" hearts"
            facts.append(Fact(title: "This creature's health",text: text))
        }
        if let age = data["Age"]?.integer { facts.append(Fact(title: "Saved age",text: age < 0 && entity.id != "minecraft:item" ? "Baby · \(age.magnitude) growth ticks remaining" : "\(age) ticks")) }
        if data["IsBaby"]?.integer == 1 { facts.append(Fact(title: "Life stage",text: "Baby")) }
        if entity.id == "minecraft:axolotl",let variant = data["Variant"]?.integer,(0..<5).contains(variant) {
            facts.append(Fact(title: "This axolotl's colour",text: ["Pink","Brown","Gold","Cyan","Blue"][variant]))
        } else if let variant = (data["variant"] ?? data["Variant"])?.text ?? data["Variant"]?.integer.map(String.init) {
            facts.append(Fact(title: "Saved variant",text: variant))
        }
        if data["PersistenceRequired"]?.integer == 1 { facts.append(Fact(title: "Persistence",text: "Marked to remain in the world instead of naturally despawning.")) }
        if data["NoAI"]?.integer == 1 { facts.append(Fact(title: "Behavior",text: "AI is disabled for this individual.")) }
        if data["Invulnerable"]?.integer == 1 { facts.append(Fact(title: "Protection",text: "Marked invulnerable.")) }
        return EntityFacts(facts: facts,health: health,maximumHealth: maximum)
    }

    static func summary(name: String,kinds: Set<String>,properties: [String:[String]]) -> String {
        if kinds.contains("entity") {
            return "\(name) is a world entity. Its saved data describes the individual creature or object, including its position, appearance and any equipment. Inspect its saved values below before changing it."
        }
        if kinds.contains("block") {
            if !properties.isEmpty {
                let states = properties.keys.sorted().prefix(4).map { $0.replacingOccurrences(of: "_",with: " ") }.joined(separator: ", ")
                return "\(name) has saved states for \(states). The state list below explains its available forms; recipes come from your installed Minecraft client."
            }
            return "\(name) is a building block with one saved form. Check its harvesting information and crafting route below; the preview uses your active resource packs."
        }
        return "\(name) is an inventory item. Its crafting route is shown when available in your installed client. A particular stack can also carry its own enchantments, damage and custom data."
    }

    static func facts(tags: [String],properties: [String:[String]]) -> [Fact] {
        var facts: [Fact] = []
        let tools = [("pickaxe","Pickaxe"),("axe","Axe"),("shovel","Shovel"),("hoe","Hoe")]
        let mining = tools.filter { tags.contains("minecraft:mineable/"+$0.0) }.map(\.1)
        if !mining.isEmpty { facts.append(Fact(title: "Mining tool",text: mining.joined(separator: " or "))) }
        for (tag,tier) in [("needs_diamond_tool","Diamond or better"),("needs_iron_tool","Iron or better"),("needs_stone_tool","Stone or better")] where tags.contains("minecraft:"+tag) {
            facts.append(Fact(title: "Required tool tier",text: tier))
        }
        let traits = [
            ("beacon_base_blocks","Building use","Can form the mineral base of a beacon."),
            ("enderman_holdable","World behavior","Endermen can pick up this block."),
            ("dragon_immune","World behavior","Resists destruction by the Ender Dragon."),
            ("wither_immune","World behavior","Resists destruction by the Wither."),
            ("infiniburn_overworld","Fire","Can sustain fire indefinitely in the Overworld."),
            ("undead","Creature group","Undead; healing and harming effects work differently."),
            ("arthropod","Creature group","Affected by Bane of Arthropods."),
            ("freeze_immune_entity_types","Protection","Immune to freezing damage."),
            ("fall_damage_immune","Protection","Does not take fall damage."),
            ("powder_snow_walkable_mobs","Movement","Can walk on powder snow."),
            ("raiders","Creature group","A member of the raid creature group."),
            ("beehive_inhabitors","Home","Can inhabit a beehive or bee nest."),
            ("piglin_loved","Trading and behavior","Attracts the interest of piglins."),
            ("piglin_repellents","World behavior","Repels piglins."),
            ("dampens_vibrations","Sound and sculk","Dampens vibrations used by sculk sensors.")
        ]
        for (tag,title,text) in traits where tags.contains("minecraft:"+tag) { facts.append(Fact(title: title,text: text)) }
        let feeds = tags.filter { $0.hasSuffix("_food") && !$0.contains("poisonous") }.map {
            String($0.dropFirst("minecraft:".count).dropLast(5)).replacingOccurrences(of: "_",with: " ")
        }
        if !feeds.isEmpty { facts.append(Fact(title: "Creature food",text: feeds.sorted().joined(separator: ", ").capitalized)) }
        if tags.contains("minecraft:parrot_poisonous_food") { facts.append(Fact(title: "Parrot warning",text: "Poisonous to parrots. Do not feed it to them.")) }
        if let age = properties["age"],let first = age.compactMap(Int.init).min(),let last = age.compactMap(Int.init).max() {
            facts.append(Fact(title: "Growth states",text: "\(first)–\(last) · \(age.count) saved stages"))
        }
        if properties["waterlogged"] != nil { facts.append(Fact(title: "Water",text: "Can store water in the same block cell.")) }
        if let directions = properties["facing"] { facts.append(Fact(title: "Orientation",text: directions.joined(separator: " · "))) }
        else if let axes = properties["axis"] { facts.append(Fact(title: "Grain direction",text: axes.map { $0.uppercased() }.joined(separator: " · "))) }
        if properties["powered"] != nil || properties["power"] != nil { facts.append(Fact(title: "Redstone",text: "Its current power state is stored with the block.")) }
        return facts
    }
}
