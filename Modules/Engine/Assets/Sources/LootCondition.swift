import CoreFoundation
import Foundation
import Minecraft
import WorldModel

indirect enum LootCondition {
    case constant(Bool)
    case rule(String)
    case chance(String, [Float?])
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
            case .chance(let label, _): result = label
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

    func probability(level: Int) -> LootChance.Probability {
        switch self {
        case .constant(let value): return .random(value ? 1 : 0)
        case .rule: return .contextual
        case .chance(_, let values): return values[level].map { .random(LootChance.threshold($0)) } ?? .unknown
        case .inverted(let term):
            switch term.probability(level: level) {
            case .contextual: return .contextual
            case .random(let value): return .random(1 - value)
            case .conditional, .unknown: return .unknown
            }
        case .conjunction(let terms), .disjunction(let terms):
            let isDisjunction = if case .disjunction = self { true } else { false }
            var probabilities: [Double] = []
            var contextual = false
            for term in terms {
                switch term.probability(level: level) {
                case .contextual: contextual = true
                case .conditional(let value):
                    contextual = true
                    probabilities.append(value)
                case .random(let value): probabilities.append(value)
                case .unknown: return .unknown
                }
            }
            if probabilities.isEmpty { return .contextual }
            if contextual {
                if isDisjunction { return .unknown }
                return .conditional(probabilities.reduce(1, *))
            }
            return .random(isDisjunction ? 1 - probabilities.reduce(1) { $0 * (1 - $1) } : probabilities.reduce(1, *))
        }
    }

    var hasRandomChance: Bool {
        switch self {
        case .constant, .rule: false
        case .chance: true
        case .inverted(let term): term.hasRandomChance
        case .conjunction(let terms), .disjunction(let terms): terms.contains(where: \.hasRandomChance)
        }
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
            guard let chance = try LootChance.constant(value["chance"], check: check) else {
                return .chance("Condition chance: Unknown (number provider)", Array(repeating: nil, count: 4))
            }
            if chance <= 0 { return .constant(false) }
            if chance >= 1 { return .constant(true) }
            return .chance("Condition chance: " + LootChance.percent(chance), Array(repeating: chance, count: 4))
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
            let values = enchantment == "minecraft:looting" ? chances.values : [chances.values[0], nil, nil, nil]
            return .chance(chances.text(enchantment: enchantmentName), values)
        case "minecraft:inverted":
            guard let term = value["term"] as? [String: Any] else { throw WorldError.invalid("Inverted loot condition has no readable term") }
            return try read(term, depth: depth + 1, check: check).negated
        case "minecraft:entity_properties":
            let targets = ["this": "Entity", "attacker": "Killer", "direct_attacker": "Direct attacker", "attacking_player": "Attacking player"]
            guard let target = value["entity"] as? String, let subject = targets[target] else { throw WorldError.invalid("Loot entity target is invalid") }
            guard let predicate = value["predicate"] else { return .constant(true) }
            let rules = try entityRules(predicate, subject: subject, check: check)
            return .rule(rules.count == 1 ? rules[0] : "(" + rules.joined(separator: " and ") + ")")
        case "minecraft:any_of", "minecraft:all_of":
            guard let terms = value["terms"] as? [[String: Any]], terms.count <= 64 else { throw WorldError.invalid("Loot condition terms are invalid") }
            let values = try terms.map { try read($0, depth: depth + 1, check: check) }
            return id == "minecraft:any_of" ? any(values) : all(values)
        case "minecraft:killed_by_player", "minecraft:match_tool", "minecraft:damage_source_properties", "minecraft:block_state_property",
            "minecraft:location_check":
            return try .rule(label(value, id: id, check: check))
        default:
            return try .chance(label(value, id: id, check: check), Array(repeating: nil, count: 4))
        }
    }

    private static func name(_ identifier: String) throws -> String {
        guard identifier.utf8.count <= 256 else { throw WorldError.invalid("Loot condition identifier exceeds 256 bytes") }
        return ResourceIdentifier(identifier).path.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static func integer(_ raw: Any, field: String) throws -> Int {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite,
            value.doubleValue.rounded(.towardZero) == value.doubleValue,
            value.doubleValue >= Double(Int32.min), value.doubleValue <= Double(Int32.max)
        else { throw WorldError.invalid("Loot " + field + " must be a 32-bit integer") }
        return value.intValue
    }

    private static func boolean(_ raw: Any, field: String) throws -> Bool {
        guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else {
            throw WorldError.invalid("Loot " + field + " must be a Boolean")
        }
        return value.boolValue
    }

    private static func identifier(_ raw: Any?, field: String) throws -> String {
        guard let value = raw as? String, !value.isEmpty, value.utf8.count <= 256 else {
            throw WorldError.invalid("Loot " + field + " is invalid or exceeds 256 bytes")
        }
        let id = ResourceIdentifier(value)
        guard !id.namespace.isEmpty, !id.path.isEmpty else { throw WorldError.invalid("Loot " + field + " has an empty namespace or path") }
        return id.identifier
    }

    private static func entityRules(_ raw: Any, subject: String, check: () throws -> Void) throws -> [String] {
        try check()
        guard let predicate = raw as? [String: Any], predicate.count <= 64 else {
            throw WorldError.invalid("Loot entity predicate is invalid or exceeds 64 fields")
        }
        var rules: [String] = []
        let flags: [String: Any] =
            try predicate["flags"].map { raw in
                guard let flags = raw as? [String: Any], flags.count <= 64 else {
                    throw WorldError.invalid("Loot entity flags are invalid or exceed 64 fields")
                }
                return flags
            } ?? [:]
        if let raw = flags["is_on_fire"] {
            let fire = try boolean(raw, field: "entity fire flag")
            rules.append(fire ? subject + " is on fire" : subject + " is not on fire")
        }
        if let raw = predicate["type"] {
            if raw is String {
                rules.append(subject + ": " + (try name(identifier(raw, field: "entity type"))))
            } else {
                rules.append("Additional " + subject.lowercased() + " type conditions")
            }
        }
        if let raw = predicate["equipment"] {
            guard let equipment = raw as? [String: [String: Any]], equipment.count <= 64 else {
                throw WorldError.invalid("Loot equipment predicate is invalid or exceeds 64 slots")
            }
            for (slot, stack) in equipment.sorted(by: { $0.key < $1.key }) {
                try check()
                let slotName = try ["mainhand": "main hand", "offhand": "off hand"][slot] ?? name(slot)
                for enchantment in try enchantments(stack, check: check) { rules.append(subject + " " + slotName + " enchantment: " + enchantment) }
                if stack.keys.contains(where: { !["enchantments", "predicates"].contains($0) })
                    || (stack["predicates"] as? [String: Any] ?? [:]).keys.contains(where: { $0 != "minecraft:enchantments" })
                    || (stack["predicates"] != nil && !(stack["predicates"] is [String: Any]))
                {
                    rules.append("Additional " + subject.lowercased() + " " + slotName + " conditions")
                }
            }
        }
        if let raw = predicate["type_specific"] { rules += try subtypeRules(raw, subject: subject, check: check) }
        if predicate.keys.contains(where: { !["flags", "type", "equipment", "type_specific"].contains($0) })
            || flags.keys.contains(where: { $0 != "is_on_fire" })
        {
            rules.append("Additional " + subject.lowercased() + " properties")
        }
        return rules.isEmpty ? [subject + " is present"] : rules
    }

    private static func subtypeRules(_ raw: Any, subject: String, check: () throws -> Void) throws -> [String] {
        try check()
        guard let value = raw as? [String: Any], value.count <= 64 else { throw WorldError.invalid("Loot entity subtype is invalid or exceeds 64 fields") }
        let type = try identifier(value["type"], field: "entity subtype")
        let known: Set<String>
        var rules: [String]
        switch type {
        case "minecraft:raider":
            known = ["type", "is_captain", "has_raid"]
            let captain = try boolean(value["is_captain"] ?? false, field: "raid captain flag")
            let raid = try boolean(value["has_raid"] ?? false, field: "raid presence flag")
            let role = captain ? subject + " is a raid captain" : subject + " is a raider (not a captain)"
            rules = [role + (raid ? " with an assigned or nearby raid" : " without an assigned or nearby raid")]
        case "minecraft:slime":
            known = ["type", "size"]
            rules = try slimeRules(value["size"], subject: subject, check: check)
        case "minecraft:frog":
            known = ["type", "variant"]
            guard let raw = value["variant"] else { throw WorldError.invalid("Loot frog predicate is missing its variant") }
            if let variant = raw as? String {
                let tag = variant.hasPrefix("#")
                let id = try identifier(tag ? String(variant.dropFirst()) : variant, field: "frog variant")
                let label = ResourceIdentifier(id).namespace == "minecraft" ? try name(id) : id
                rules = [subject + " frog variant" + (tag ? " tag: " : ": ") + label]
            } else {
                rules = [subject + " is a frog", "Additional " + subject.lowercased() + " frog variant conditions"]
            }
        default:
            return ["Additional " + subject.lowercased() + " subtype conditions (" + type + ")"]
        }
        if value.keys.contains(where: { !known.contains($0) }) { rules.append("Additional " + subject.lowercased() + " subtype properties") }
        return rules
    }

    private static func slimeRules(_ raw: Any?, subject: String, check: () throws -> Void) throws -> [String] {
        try check()
        guard let raw else { return [subject + " is a slime or magma cube"] }
        let lower: Int?
        let upper: Int?
        var additional = false
        if let bounds = raw as? [String: Any] {
            guard bounds.count <= 64 else { throw WorldError.invalid("Loot slime size exceeds 64 fields") }
            lower = try bounds["min"].map { try integer($0, field: "slime size") }
            upper = try bounds["max"].map { try integer($0, field: "slime size") }
            additional = bounds.keys.contains(where: { !["min", "max"].contains($0) })
        } else {
            lower = try integer(raw, field: "slime size")
            upper = lower
        }
        let size: String
        if let lower, let upper {
            guard lower <= upper else { throw WorldError.invalid("Loot slime size has reversed bounds") }
            size = lower == upper ? " = \(lower)" : " \(lower)…\(upper)"
        } else if let lower {
            size = " ≥ \(lower)"
        } else if let upper {
            size = " ≤ \(upper)"
        } else {
            size = ""
        }
        var rules = [size.isEmpty ? subject + " is a slime or magma cube" : subject + " size" + size + " (slimes and magma cubes)"]
        if additional { rules.append("Additional " + subject.lowercased() + " slime size conditions") }
        return rules
    }

    private static func damageRules(_ raw: Any?, check: () throws -> Void) throws -> [String] {
        try check()
        guard let raw else { return ["Damage source is present"] }
        guard let predicate = raw as? [String: Any], predicate.count <= 64 else {
            throw WorldError.invalid("Loot damage predicate is invalid or exceeds 64 fields")
        }
        var rules: [String] = []
        if let raw = predicate["tags"] {
            guard let tags = raw as? [[String: Any]], tags.count <= 64 else { throw WorldError.invalid("Loot damage tags are invalid or exceed 64 entries") }
            for tag in tags {
                try check()
                let id = try identifier(tag["id"], field: "damage tag")
                guard let raw = tag["expected"] else { throw WorldError.invalid("Loot damage tag is missing its expected value") }
                let expected = try boolean(raw, field: "damage tag expectation")
                let title = id.hasPrefix("minecraft:is_") ? try name("minecraft:" + String(id.dropFirst("minecraft:is_".count))) : id
                rules.append((expected ? "Damage type tag: " : "Damage type excludes tag: ") + title)
                if tag.keys.contains(where: { !["id", "expected"].contains($0) }) { rules.append("Additional damage tag conditions") }
            }
        }
        for (key, subject) in [("source_entity", "Damage source entity"), ("direct_entity", "Direct damage entity")] {
            if let raw = predicate[key] { rules += try entityRules(raw, subject: subject, check: check) }
        }
        if predicate.keys.contains(where: { !["tags", "source_entity", "direct_entity"].contains($0) }) { rules.append("Additional damage source properties") }
        return rules.isEmpty ? ["Damage source is present"] : rules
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
            let levels: String
            if let range = raw as? [String: Any] {
                let lower = try range["min"].map { try integer($0, field: "enchantment level") }
                let upper = try range["max"].map { try integer($0, field: "enchantment level") }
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
                levels = "level \(try integer(raw, field: "enchantment level"))"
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
        case "minecraft:damage_source_properties":
            let rules = try damageRules(value["predicate"], check: check)
            return rules.count == 1 ? rules[0] : "(" + rules.joined(separator: " and ") + ")"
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
