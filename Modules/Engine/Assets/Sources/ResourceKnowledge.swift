import Formats
import Foundation
import Minecraft
import WorldModel

package enum ResourceKnowledge {
    package struct Fact: Codable, Sendable {
        package let title: String
        package let text: String
        package init(title: String, text: String) {
            self.title = title
            self.text = text
        }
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
        let saved = savedHealth(data)
        let health = saved.value.flatMap { $0 >= 0 ? $0 : nil }
        let maximum = saved.maximum
        var facts: [Fact] = []
        if entity.id == "minecraft:item", let stack = data["Item"] ?? data["item"], let id = stack["id"]?.text {
            let count = ItemStackSchema.countTag(in: stack)?.integer
            facts.append(Fact(title: "Contents", text: id + (count.map { " ×\($0)" } ?? "")))
        }
        if entity.id == "minecraft:area_effect_cloud" {
            if let radius = (data["Radius"] ?? data["radius"])?.number, radius.isFinite, radius >= 0 {
                facts.append(Fact(title: "Radius", text: String(format: "%g blocks", radius)))
            }
            if let duration = (data["Duration"] ?? data["duration"])?.integer {
                facts.append(Fact(title: "Saved duration", text: "\(duration) ticks"))
            }
        }
        if let health {
            facts.append(Fact(title: "Health", text: String(format: "%g HP", health)))
        }
        if let age = data["Age"]?.integer {
            let growing = age < 0 && entity.id.hasPrefix("minecraft:") && entity.id != "minecraft:item"
            facts.append(Fact(title: "Saved age", text: growing ? "Baby · \(age.magnitude) growth ticks remaining" : "\(age) ticks"))
        }
        if data["IsBaby"]?.integer == 1 { facts.append(Fact(title: "Life stage", text: "Baby")) }
        if entity.id == "minecraft:axolotl", let variant = data["Variant"]?.integer, (0..<5).contains(variant) {
            facts.append(Fact(title: "This axolotl's colour", text: ["Pink", "Brown", "Gold", "Cyan", "Blue"][variant]))
        } else if let variant = (data["variant"] ?? data["Variant"])?.text ?? data["Variant"]?.integer.map(String.init) {
            facts.append(Fact(title: "Saved variant", text: variant))
        }
        if data["PersistenceRequired"]?.integer == 1 {
            facts.append(Fact(title: "Persistence", text: "Marked to remain in the world instead of naturally despawning."))
        }
        if data["NoAI"]?.integer == 1 { facts.append(Fact(title: "Behavior", text: "AI is disabled for this individual.")) }
        if data["Invulnerable"]?.integer == 1 { facts.append(Fact(title: "Protection", text: "Marked invulnerable.")) }
        return EntityFacts(facts: facts, health: health, maximumHealth: maximum)
    }

    package static func savedHealth(_ data: NBT) -> (value: Double?, maximum: Double?, attribute: NBT?) {
        let value = (data["Health"] ?? data["health"])?.number.flatMap { $0.isFinite ? $0 : nil }
        var maximum: Double?
        var source: NBT?
        if case .list(_, let attributes)? = data["attributes"] ?? data["Attributes"] {
            for attribute in attributes {
                let name = (attribute["id"] ?? attribute["Name"])?.text ?? ""
                guard ["minecraft:max_health", "minecraft:generic.max_health", "generic.max_health", "generic.maxHealth"].contains(name) else { continue }
                source = attribute
                if let value = attributeValue(attribute), value > 0 { maximum = value }
            }
        }
        return (value, maximum, source)
    }

    package static func attributeValue(_ attribute: NBT?) -> Double? {
        guard let attribute else { return nil }
        guard let base = (attribute["base"] ?? attribute["Base"])?.number, base.isFinite else { return nil }
        guard let stored = attribute["modifiers"] ?? attribute["Modifiers"] else { return base }
        guard case .list(let type, let modifiers) = stored, type == 10 || modifiers.isEmpty, modifiers.count <= 1024 else { return nil }
        var additions = 0.0
        var multipliers: [Double] = []
        var totals: [Double] = []
        var identities: Set<String> = []
        for modifier in modifiers {
            let identity: String
            if let id = modifier["id"]?.text, let canonical = modifierIdentity(id) {
                identity = canonical
            } else if case .ints(let value)? = modifier["UUID"], value.count == 4 {
                identity = value.map(String.init).joined(separator: ",")
            } else if let id = modifier["UUID"]?.text, let uuid = UUID(uuidString: id) {
                identity = uuid.uuidString
            } else {
                return nil
            }
            guard identities.insert(identity).inserted, let amount = (modifier["amount"] ?? modifier["Amount"])?.number, amount.isFinite else { return nil }
            let operation =
                modifier["operation"]?.text
                ?? modifier["Operation"]?.integer.flatMap { (0...2).contains($0) ? ["add_value", "add_multiplied_base", "add_multiplied_total"][$0] : nil }
            switch operation {
            case "add_value": additions += amount
            case "add_multiplied_base": multipliers.append(amount)
            case "add_multiplied_total": totals.append(amount)
            default: return nil
            }
        }
        let adjusted = base + additions
        var result = adjusted
        for amount in multipliers { result += adjusted * amount }
        for amount in totals { result *= 1 + amount }
        return result.isFinite ? result : nil
    }

    private static func modifierIdentity(_ text: String) -> String? {
        guard text.utf8.count <= 1024 else { return nil }
        let id = ResourceIdentifier(text)
        func valid(_ value: String, path: Bool) -> Bool {
            !value.isEmpty && value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0) || path && $0 == 47 }
        }
        return valid(id.namespace, path: false) && valid(id.path, path: true) ? id.identifier : nil
    }

    static func summary(name: String, kinds: Set<String>, properties: [String: [String]]) -> String {
        if kinds.contains("entity") || kinds.contains("effect") { return "" }
        if kinds.contains("block") {
            if !properties.isEmpty {
                let states = properties.keys.sorted().prefix(4).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
                return "Block states: \(states)."
            }
            return "A building block."
        }
        return "An inventory item."
    }

    static func facts(tags: [String], properties: [String: [String]]) -> [Fact] {
        var facts: [Fact] = []
        let tools = [("pickaxe", "Pickaxe"), ("axe", "Axe"), ("shovel", "Shovel"), ("hoe", "Hoe")]
        let mining = tools.filter { tags.contains("minecraft:mineable/" + $0.0) }.map(\.1)
        if !mining.isEmpty { facts.append(Fact(title: "Mining tool", text: mining.joined(separator: " or "))) }
        for (tag, tier) in [("needs_diamond_tool", "Diamond or better"), ("needs_iron_tool", "Iron or better"), ("needs_stone_tool", "Stone or better")]
        where tags.contains("minecraft:" + tag) {
            facts.append(Fact(title: "Required tool tier", text: tier))
        }
        let traits = [
            ("beacon_base_blocks", "Building use", "Can form the mineral base of a beacon."),
            ("enderman_holdable", "World behavior", "Endermen can pick up this block."),
            ("dragon_immune", "World behavior", "Resists destruction by the Ender Dragon."),
            ("wither_immune", "World behavior", "Resists destruction by the Wither."),
            ("infiniburn_overworld", "Fire", "Can sustain fire indefinitely in the Overworld."),
            ("undead", "Creature group", "Undead; healing and harming effects work differently."),
            ("arthropod", "Creature group", "Affected by Bane of Arthropods."),
            ("freeze_immune_entity_types", "Protection", "Immune to freezing damage."),
            ("fall_damage_immune", "Protection", "Does not take fall damage."),
            ("powder_snow_walkable_mobs", "Movement", "Can walk on powder snow."),
            ("raiders", "Creature group", "A member of the raid creature group."),
            ("beehive_inhabitors", "Home", "Can inhabit a beehive or bee nest."),
            ("piglin_loved", "Trading and behavior", "Attracts the interest of piglins."),
            ("piglin_repellents", "World behavior", "Repels piglins."),
            ("dampens_vibrations", "Sound and sculk", "Dampens vibrations used by sculk sensors."),
        ]
        for (tag, title, text) in traits where tags.contains("minecraft:" + tag) { facts.append(Fact(title: title, text: text)) }
        let feeds = tags.filter { $0.hasSuffix("_food") && !$0.contains("poisonous") }.map {
            String($0.dropFirst("minecraft:".count).dropLast(5)).replacingOccurrences(of: "_", with: " ")
        }
        if !feeds.isEmpty { facts.append(Fact(title: "Creature food", text: feeds.sorted().joined(separator: ", ").capitalized)) }
        if tags.contains("minecraft:parrot_poisonous_food") {
            facts.append(Fact(title: "Parrot warning", text: "Poisonous to parrots. Do not feed it to them."))
        }
        if let age = properties["age"], let first = age.compactMap(Int.init).min(), let last = age.compactMap(Int.init).max() {
            facts.append(Fact(title: "Growth states", text: "\(first)–\(last) · \(age.count) saved stages"))
        }
        if properties["waterlogged"] != nil { facts.append(Fact(title: "Water", text: "Can store water in the same block cell.")) }
        if let directions = properties["facing"] {
            facts.append(Fact(title: "Orientation", text: directions.joined(separator: " · ")))
        } else if let axes = properties["axis"] {
            facts.append(Fact(title: "Grain direction", text: axes.map { $0.uppercased() }.joined(separator: " · ")))
        }
        if properties["powered"] != nil || properties["power"] != nil {
            facts.append(Fact(title: "Redstone", text: "Its current power state is stored with the block."))
        }
        return facts
    }
}
