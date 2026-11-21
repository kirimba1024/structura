import CoreFoundation
import Foundation
import Minecraft
import WorldModel

indirect enum LootCondition {
    case constant(Bool)
    case rule(String)
    case conjunction([Self])
    case disjunction([Self])
    case inverted(Self)

    var isNever: Bool { if case .constant(false) = self { true } else { false } }

    var negated: Self {
        switch self {
        case .constant(let value): .constant(!value)
        case .inverted(let value): value
        default: .inverted(self)
        }
    }

    static func all(_ values: [Self]) -> Self {
        var terms: [Self] = []
        for value in values {
            switch value {
            case .constant(false): return .constant(false)
            case .constant(true): break
            case .conjunction(let children): terms.append(contentsOf: children)
            default: terms.append(value)
            }
        }
        if terms.isEmpty { return .constant(true) }
        if terms.count == 1 { return terms[0] }
        return .conjunction(terms)
    }

    static func any(_ values: [Self]) -> Self {
        var terms: [Self] = []
        for value in values {
            switch value {
            case .constant(true): return .constant(true)
            case .constant(false): break
            case .disjunction(let children): terms.append(contentsOf: children)
            default: terms.append(value)
            }
        }
        if terms.isEmpty { return .constant(false) }
        if terms.count == 1 { return terms[0] }
        return .disjunction(terms)
    }

    func rules(check: () throws -> Void) throws -> [String] {
        if case .constant(true) = self { return [] }
        var budget = 256
        func text(_ value: Self) throws -> String {
            try check()
            budget -= 1
            guard budget >= 0 else { throw WorldError.invalid("Loot condition expression exceeds 256 nodes") }
            let result: String
            switch value {
            case .constant(let value): result = value ? "Always" : "Never"
            case .rule(let label): result = label
            case .inverted(let term): result = "Not: " + (try text(term))
            case .conjunction(let terms): result = "(" + (try terms.map(text).joined(separator: " and ")) + ")"
            case .disjunction(let terms): result = "(" + (try terms.map(text).joined(separator: " or ")) + ")"
            }
            guard result.utf8.count <= 8192 else { throw WorldError.invalid("Loot condition text exceeds 8192 bytes") }
            return result
        }
        if case .conjunction(let terms) = self { return try terms.map(text) }
        return [try text(self)]
    }

    static func read(_ object: [String: Any], check: () throws -> Void) throws -> Self {
        guard let raw = object["conditions"] else { return .constant(true) }
        guard let values = raw as? [[String: Any]], values.count <= 64 else { throw WorldError.invalid("Loot conditions are invalid or exceed 64 entries") }
        return try all(values.map { try read($0, depth: 0, check: check) })
    }

    private static func read(_ value: [String: Any], depth: Int, check: () throws -> Void) throws -> Self {
        try check()
        guard depth < 16 else { throw WorldError.invalid("Loot condition nesting exceeds 16 levels") }
        let id = value["condition"] as? String ?? "unknown condition"
        switch id {
        case "minecraft:random_chance":
            guard let chance = try LootChance.constant(value["chance"], check: check) else { return .rule("Condition chance: Unknown (number provider)") }
            if chance <= 0 { return .constant(false) }
            if chance >= 1 { return .constant(true) }
            return .rule("Condition chance: " + LootChance.percent(chance))
        case "minecraft:random_chance_with_enchanted_bonus", "minecraft:table_bonus":
            guard let enchantment = value["enchantment"] as? String, !enchantment.isEmpty else {
                throw WorldError.invalid("Loot chance has no enchantment identifier")
            }
            let enchantmentName = try name(enchantment)
            let chances: LootChance
            if id == "minecraft:table_bonus" {
                chances = try LootChance.table(value["chances"], check: check)
            } else {
                chances = try LootChance.enchanted(value, check: check)
            }
            if let fixed = chances.fixed { return .constant(fixed) }
            return .rule(chances.text(enchantment: enchantmentName))
        case "minecraft:inverted":
            guard let term = value["term"] as? [String: Any] else { throw WorldError.invalid("Inverted loot condition has no readable term") }
            return try read(term, depth: depth + 1, check: check).negated
        case "minecraft:any_of", "minecraft:all_of":
            guard let terms = value["terms"] as? [[String: Any]], terms.count <= 64 else { throw WorldError.invalid("Loot condition terms are invalid") }
            let values = try terms.map { try read($0, depth: depth + 1, check: check) }
            return id == "minecraft:any_of" ? any(values) : all(values)
        default: return try .rule(label(value, id: id, check: check))
        }
    }

    private static func name(_ identifier: String) throws -> String {
        guard identifier.utf8.count <= 256 else { throw WorldError.invalid("Loot condition identifier exceeds 256 bytes") }
        return ResourceIdentifier(identifier).path.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static func enchantments(_ predicate: [String: Any], check: () throws -> Void) throws -> [String] {
        let predicates = predicate["predicates"] as? [String: Any]
        guard let raw = predicates?["minecraft:enchantments"] ?? predicate["enchantments"] else { return [] }
        guard let values = raw as? [[String: Any]], values.count <= 64 else { throw WorldError.invalid("Loot enchantment predicates are invalid") }
        return try values.map { value in
            try check()
            let ids =
                value["enchantments"] as? [String] ?? (value["enchantments"] as? String).map { [$0] }
                ?? (value["enchantment"] as? String).map { [$0] } ?? []
            guard ids.count <= 64 else { throw WorldError.invalid("Loot enchantment predicate exceeds 64 identifiers") }
            let names: String
            if ids.isEmpty {
                names = "Matching enchantment"
            } else {
                names = try ids.map {
                    try check()
                    return try name($0)
                }.joined(separator: " or ")
            }
            let group = ids.count > 1 ? "(" + names + ")" : names
            guard let raw = value["levels"] else { return group }
            func integer(_ raw: Any) throws -> Int {
                guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                    number.doubleValue.rounded(.towardZero) == number.doubleValue,
                    number.doubleValue >= Double(Int32.min), number.doubleValue <= Double(Int32.max)
                else { throw WorldError.invalid("Loot enchantment level must be a 32-bit integer") }
                return number.intValue
            }
            let levels: String
            if let range = raw as? [String: Any] {
                let lower = try range["min"].map(integer)
                let upper = try range["max"].map(integer)
                if let lower, let upper {
                    levels = lower == upper ? "level \(lower)" : "level \(lower)…\(upper)"
                } else if let lower {
                    levels = "level ≥ \(lower)"
                } else if let upper {
                    levels = "level ≤ \(upper)"
                } else {
                    levels = "any level"
                }
            } else {
                levels = "level \(try integer(raw))"
            }
            return group + " (" + levels + ")"
        }
    }

    private static func label(_ value: [String: Any], id: String, check: () throws -> Void) throws -> String {
        switch id {
        case "minecraft:killed_by_player": return "Killed by a player"
        case "minecraft:survives_explosion": return "Survives the explosion"
        case "minecraft:match_tool":
            let predicate = value["predicate"] as? [String: Any] ?? [:]
            var rules: [String] = []
            let items = predicate["items"] as? [String] ?? (predicate["items"] as? String).map { [$0] } ?? []
            guard items.count <= 64 else { throw WorldError.invalid("Loot tool predicate exceeds 64 items") }
            if !items.isEmpty {
                rules.append(
                    "Tool: "
                        + (try items.map {
                            try check()
                            return try name($0)
                        }.joined(separator: " or ")))
            }
            let enchantments = try enchantments(predicate, check: check)
            if !enchantments.isEmpty { rules.append("Enchantment: " + enchantments.joined(separator: " and ")) }
            let predicates = predicate["predicates"] as? [String: Any] ?? [:]
            if predicate.keys.contains(where: { !["items", "enchantments", "predicates"].contains($0) })
                || predicates.keys.contains(where: { $0 != "minecraft:enchantments" })
            {
                rules.append("Additional tool conditions")
            }
            if rules.isEmpty { return "Requires matching tool and enchantment conditions" }
            return rules.count == 1 ? rules[0] : "(" + rules.joined(separator: " and ") + ")"
        case "minecraft:entity_properties":
            let subject =
                ["this": "Entity", "attacker": "Killer", "direct_attacker": "Direct attacker", "attacking_player": "Attacking player"][
                    value["entity"] as? String ?? "this"] ?? "Entity"
            if let predicate = value["predicate"] as? [String: Any] {
                var rules: [String] = []
                let flags = predicate["flags"] as? [String: Any] ?? [:]
                if let fire = flags["is_on_fire"] as? Bool { rules.append(fire ? subject + " is on fire" : subject + " is not on fire") }
                if let type = predicate["type"] as? String { rules.append(subject + ": " + (try name(type))) }
                if let equipment = predicate["equipment"] as? [String: [String: Any]] {
                    guard equipment.count <= 64 else { throw WorldError.invalid("Loot equipment predicate exceeds 64 slots") }
                    for (slot, stack) in equipment.sorted(by: { $0.key < $1.key }) {
                        try check()
                        let slotName = try ["mainhand": "main hand", "offhand": "off hand"][slot] ?? name(slot)
                        for enchantment in try enchantments(stack, check: check) { rules.append(subject + " " + slotName + " enchantment: " + enchantment) }
                        if stack.keys.contains(where: { !["enchantments", "predicates"].contains($0) })
                            || (stack["predicates"] as? [String: Any] ?? [:]).keys.contains(where: { $0 != "minecraft:enchantments" })
                        {
                            rules.append("Additional " + subject.lowercased() + " " + slotName + " conditions")
                        }
                    }
                }
                if predicate.keys.contains(where: { !["flags", "type", "equipment"].contains($0) }) || flags.keys.contains(where: { $0 != "is_on_fire" }) {
                    rules.append("Additional " + subject.lowercased() + " properties")
                }
                if !rules.isEmpty { return rules.count == 1 ? rules[0] : "(" + rules.joined(separator: " and ") + ")" }
            }
            return "Requires matching " + subject.lowercased() + " properties"
        case "minecraft:block_state_property":
            guard let block = value["block"] as? String, let properties = value["properties"] as? [String: Any], properties.count <= 64 else {
                return "Requires matching block states"
            }
            let states = try properties.sorted(by: { $0.key < $1.key }).map { key, raw in
                try check()
                guard key.utf8.count <= 256 else { throw WorldError.invalid("Loot block property exceeds 256 bytes") }
                if let exact = raw as? String, exact.utf8.count <= 256 { return key + " = " + exact }
                if let range = raw as? [String: String], range.values.allSatisfy({ $0.utf8.count <= 256 }) {
                    return key + " = " + (range["min"] ?? "any") + "…" + (range["max"] ?? "any")
                }
                return "matching " + key
            }
            return "Block state: " + (try name(block)) + (states.isEmpty ? "" : " · " + states.joined(separator: ", "))
        default: break
        }
        guard id.utf8.count <= 256 else { throw WorldError.invalid("Loot condition identifier exceeds 256 bytes") }
        return "Loot condition: " + ResourceIdentifier(id).path.replacingOccurrences(of: "_", with: " ")
    }
}
