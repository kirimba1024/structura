import Foundation
import Minecraft
import WorldModel

enum LootItemRule {
    static func read(_ effect: [String: Any], check: () throws -> Void) throws -> String? {
        try check()
        let type = effect["function"] as? String ?? ""
        switch type {
        case "minecraft:set_potion":
            return "Set potion: " + (try name(identifier(effect["id"]), check: check))
        case "minecraft:set_ominous_bottle_amplifier":
            guard let provider = effect["amplifier"] else { throw WorldError.invalid("Loot bottle rule is missing its amplifier") }
            guard let range = try LootCount.integerRange(provider, check: check) else { return "Set ominous bottle level: Unknown" }
            let levels = ["I", "II", "III", "IV", "V"]
            let lower = levels[min(4, max(0, range.lowerBound))]
            let upper = levels[min(4, max(0, range.upperBound))]
            return "Set ominous bottle level: " + (lower == upper ? lower : lower + "–" + upper)
        case "minecraft:copy_components":
            let source = try identifier(effect["source"])
            let include = try effect["include"].map { try identifiers($0, check: check) }
            let exclude = try effect["exclude"].map { try identifiers($0, check: check) } ?? []
            let selected = include.map { $0.filter { !exclude.contains($0) } }
            let names = try selected.map { try $0.map { try componentName($0, check: check) } }
            let content: String
            if let names {
                content = names.isEmpty ? "no item data" : names.joined(separator: ", ")
            } else {
                content = "all available item data"
            }
            let origin = source == "minecraft:block_entity" ? "block entity" : "unknown source (" + source + ")"
            var rule = "Copy from " + origin + " when present: " + content
            if include == nil, !exclude.isEmpty {
                rule += ". Exclude: " + (try exclude.map { try componentName($0, check: check) }).joined(separator: ", ")
            }
            return rule
        case "minecraft:copy_state":
            let block = try identifier(effect["block"])
            guard let raw = effect["properties"] else { throw WorldError.invalid("Loot block state rule is missing its properties") }
            let properties = try identifiers(raw, check: check)
            let names = try properties.map { property in
                let label = try name(property, check: check)
                return ResourceIdentifier(property).namespace == "minecraft" ? label.lowercased() : label
            }
            let content = names.isEmpty ? "no properties" : names.joined(separator: ", ")
            return "Copy matching block state: " + content + " (" + (try name(block, check: check)) + ")"
        case "minecraft:set_components", "minecraft:set_damage", "minecraft:set_name", "minecraft:set_instrument", "minecraft:set_stew_effect",
            "minecraft:set_nbt", "minecraft:copy_nbt", "minecraft:copy_name":
            return "Unknown item data change: " + type
        default:
            return nil
        }
    }

    private static func identifier(_ raw: Any?) throws -> String {
        guard let value = raw as? String, !value.isEmpty, value.utf8.count <= 256 else {
            throw WorldError.invalid("Loot item data name is invalid or exceeds 256 bytes")
        }
        let id = ResourceIdentifier(value)
        guard !id.namespace.isEmpty, !id.path.isEmpty else { throw WorldError.invalid("Loot item data name has an empty namespace or path") }
        return id.identifier
    }

    private static func identifiers(_ raw: Any, check: () throws -> Void) throws -> [String] {
        guard let values = raw as? [Any], values.count <= 64 else { throw WorldError.invalid("Loot item data list is invalid or exceeds 64 entries") }
        return try values.map {
            try check()
            return try identifier($0)
        }
    }

    private static func name(_ identifier: String, check: () throws -> Void) throws -> String {
        try check()
        let id = ResourceIdentifier(identifier)
        return id.namespace == "minecraft" ? id.path.replacingOccurrences(of: "_", with: " ").capitalized : id.identifier
    }

    private static func componentName(_ identifier: String, check: () throws -> Void) throws -> String {
        let labels = [
            "minecraft:container": "stored items", "minecraft:container_loot": "loot table", "minecraft:hide_additional_tooltip": "extra tooltip visibility",
            "minecraft:profile": "player profile", "minecraft:pot_decorations": "pot decorations",
        ]
        if let label = labels[identifier] {
            try check()
            return label
        }
        let label = try name(identifier, check: check)
        return ResourceIdentifier(identifier).namespace == "minecraft" ? label.lowercased() : label
    }
}
