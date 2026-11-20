import Formats
import Foundation
import Minecraft
import Synchronization
import WorldModel

package final class ResourceRecipes: Sendable {
    package struct Ingredient: Sendable {
        package let alternatives: [String]
        package var identifier: String { alternatives[0] }
    }
    package struct Recipe: Identifiable, Sendable {
        package let id: String
        package let method: String
        package let grid: [Ingredient?]
        package let result: String
        package let count: Int
        package let ticks: Int?
    }
    package struct Drop: Sendable, Hashable {
        package let identifier: String
        package let conditions: [String]
    }
    package struct Loot: Sendable {
        package let found: Bool
        package let drops: [Drop]
        package let unresolved: [String]
    }
    private struct Cache {
        var values: [String: [Recipe]] = [:]
        var order: [String] = []
        var drops: [String: Loot] = [:]
        var dropOrder: [String] = []
    }
    private let archives: [URL]
    private let paths: [String]
    private let cache = Mutex(Cache())

    package init(archives: [URL], paths: [String]) {
        self.archives = archives
        self.paths = paths.sorted()
    }

    package func recipes(for identifier: String, check: @Sendable () throws -> Void = {}) throws -> [Recipe] {
        if let ready = cache.withLock({ $0.values[identifier] }) { return ready }
        guard let first = archives.first, ResourceIdentifier(identifier).namespace == "minecraft" else { return [] }
        let name = ResourceIdentifier(identifier).path
        let candidates = paths.filter {
            let file = URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent
            return file == name || file.hasPrefix(name + "_")
        }
        guard !candidates.isEmpty else { return [] }
        try check()
        let archive = try ZipArchive(url: first, packs: Array(archives.dropFirst()))
        var recipes: [Recipe] = []
        for path in candidates.prefix(12) {
            try check()
            guard let data = try archive.read(path), let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                let recipe = try Self.recipe(root, id: path), recipe.result == identifier
            else { continue }
            recipes.append(recipe)
        }
        cache.withLock {
            $0.values[identifier] = recipes
            $0.order.removeAll { $0 == identifier }
            $0.order.append(identifier)
            while $0.order.count > 32 { $0.values[$0.order.removeFirst()] = nil }
        }
        return recipes
    }

    package func drops(for identifier: String, entity: Bool, check: @Sendable () throws -> Void = {}) throws -> [String] {
        Array(Set(try loot(for: identifier, entity: entity, check: check)?.drops.map(\.identifier) ?? [])).sorted()
    }

    package func loot(for identifier: String, entity: Bool, check: @Sendable () throws -> Void = {}) throws -> Loot? {
        try check()
        let key = identifier + (entity ? "/entity" : "/block")
        if let ready = cache.withLock({ $0.drops[key] }) { return ready }
        guard let first = archives.first else { return nil }
        let id = ResourceIdentifier(identifier)
        let archive = try ZipArchive(url: first, packs: Array(archives.dropFirst()))
        var bytes = 0
        var resources = 0
        func read(_ identifier: String, tag: Bool) throws -> [String: Any]? {
            try check()
            resources += 1
            guard resources <= 256 else { throw WorldError.invalid("Loot references exceed 256 resources") }
            let id = ResourceIdentifier(identifier)
            let folders = tag ? ["tags/items/", "tags/item/"] : ["loot_table/", "loot_tables/"]
            let paths = folders.map { "data/" + id.namespace + "/" + $0 + id.path + ".json" }
            func object(_ data: Data) throws -> [String: Any] {
                try check()
                bytes += data.count
                guard bytes <= 8 << 20 else { throw WorldError.invalid("Loot resources exceed 8 MiB") }
                guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw WorldError.invalid("Loot resource is not an object")
                }
                return value
            }
            if !tag {
                for path in paths { if let data = try archive.read(path, limit: 1 << 20) { return try object(data) } }
                return nil
            }
            var values: [Any] = []
            var found = false
            try archive.readLayers(paths, limit: 1 << 20) { data in
                let root = try object(data)
                guard let entries = root["values"] as? [Any] else { throw WorldError.invalid("Loot item tag has no readable values") }
                if root["replace"] as? Bool == true { values = [] }
                values += entries
                guard values.count <= 4096 else { throw WorldError.invalid("Loot item tag exceeds 4096 entries") }
                found = true
            }
            return found ? ["values": values] : nil
        }
        let table = id.namespace + ":" + (entity ? "entities/" : "blocks/") + id.path
        let root = try read(table, tag: false)
        let result =
            try root.map { root in
                try Self.loot(root, tables: { try read($0, tag: false) }, tags: { try read($0, tag: true) }, check: check)
            } ?? Loot(found: false, drops: [], unresolved: [])
        cache.withLock {
            $0.drops[key] = result
            $0.dropOrder.removeAll { $0 == key }
            $0.dropOrder.append(key)
            while $0.dropOrder.count > 32 { $0.drops[$0.dropOrder.removeFirst()] = nil }
        }
        return result
    }

    package static func drops(_ root: [String: Any], check: () throws -> Void = {}) throws -> [String] {
        Array(Set(try loot(root, check: check).drops.map(\.identifier))).sorted()
    }

    package static func loot(
        _ root: [String: Any], tables: (String) throws -> [String: Any]? = { _ in nil }, tags: (String) throws -> [String: Any]? = { _ in nil },
        check: () throws -> Void = {}
    ) throws -> Loot {
        var result: [Drop] = []
        var seenDrops = Set<Drop>()
        var unresolved = Set<String>()
        var visited = 0
        func conditions(_ object: [String: Any]) throws -> [String] {
            guard let raw = object["conditions"] else { return [] }
            guard let values = raw as? [[String: Any]], values.count <= 64 else { throw WorldError.invalid("Loot conditions are invalid or exceed 64 entries") }
            return try values.map { try lootCondition($0, depth: 0) }
        }
        func item(_ identifier: String, rules: [String]) {
            var seen = Set<String>()
            let drop = Drop(identifier: ResourceIdentifier(identifier).identifier, conditions: rules.filter { seen.insert($0).inserted })
            if seenDrops.insert(drop).inserted { result.append(drop) }
        }
        func tag(_ identifier: String, rules: [String], depth: Int, active: Set<String>, required: Bool = true) throws {
            try check()
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            let id = ResourceIdentifier(identifier).identifier
            let key = "tag:" + id
            guard !active.contains(key) else {
                unresolved.insert("Cyclic item tag · " + id)
                return
            }
            guard let root = try tags(id) else {
                if required { unresolved.insert("Missing item tag · " + id) }
                return
            }
            guard let values = root["values"] as? [Any], values.count <= 4096 else { throw WorldError.invalid("Loot item tag values are invalid") }
            for value in values {
                try check()
                visited += 1
                guard visited <= 4096 else { throw WorldError.invalid("Loot table contains too many entries") }
                let fields = value as? [String: Any]
                guard let name = value as? String ?? fields?["id"] as? String else { throw WorldError.invalid("Loot item tag member is invalid") }
                if name.hasPrefix("#") {
                    try tag(
                        String(name.dropFirst()), rules: rules, depth: depth + 1, active: active.union([key]), required: fields?["required"] as? Bool ?? true)
                } else {
                    item(name, rules: rules)
                }
            }
        }
        func entries(_ values: [[String: Any]], inherited: [String], depth: Int, active: Set<String>) throws {
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            for entry in values {
                try check()
                visited += 1
                guard visited <= 4096 else { throw WorldError.invalid("Loot table contains too many entries") }
                let rules = inherited + (try conditions(entry))
                guard rules.count <= 128 else { throw WorldError.invalid("A loot path exceeds 128 conditions") }
                let type = entry["type"] as? String ?? "unknown entry"
                if type == "minecraft:item", let id = entry["name"] as? String {
                    item(id, rules: rules)
                } else if type == "minecraft:tag", let id = entry["name"] as? String {
                    try tag(id, rules: rules, depth: depth + 1, active: active)
                } else if type == "minecraft:loot_table" {
                    if let inline = entry["value"] as? [String: Any] {
                        try table(inline, inherited: rules, depth: depth + 1, active: active)
                    } else if let name = entry["value"] as? String ?? entry["name"] as? String {
                        let id = ResourceIdentifier(name).identifier
                        let key = "table:" + id
                        if active.contains(key) {
                            unresolved.insert("Cyclic loot table · " + id)
                        } else if let root = try tables(id) {
                            try table(root, inherited: rules, depth: depth + 1, active: active.union([key]))
                        } else {
                            unresolved.insert("Missing loot table · " + id)
                        }
                    } else {
                        unresolved.insert("Loot table reference has no readable value")
                    }
                } else if !["minecraft:empty", "minecraft:alternatives", "minecraft:sequence", "minecraft:group"].contains(type) {
                    unresolved.insert(type + (entry["name"].map { " · \($0)" } ?? ""))
                }
                if let children = entry["children"] as? [[String: Any]] {
                    for (index, child) in children.enumerated() {
                        var preceding: [String] = []
                        if index > 0 {
                            if type == "minecraft:alternatives" { preceding = ["Earlier alternatives did not match"] }
                            if type == "minecraft:sequence" { preceding = ["Earlier sequence entries succeeded"] }
                        }
                        try entries([child], inherited: rules + preceding, depth: depth + 1, active: active)
                    }
                }
            }
        }
        func table(_ root: [String: Any], inherited: [String], depth: Int, active: Set<String>) throws {
            try check()
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            let pools: [[String: Any]]
            if let raw = root["pools"] {
                guard let values = raw as? [[String: Any]], values.count <= 256 else {
                    throw WorldError.invalid("Loot pools are invalid or exceed 256 entries")
                }
                pools = values
            } else {
                pools = []
            }
            for pool in pools {
                guard let values = pool["entries"] as? [[String: Any]] else { throw WorldError.invalid("Loot pool has no readable entries") }
                try entries(values, inherited: inherited + conditions(pool), depth: depth, active: active)
            }
        }
        try table(root, inherited: [], depth: 0, active: [])
        return Loot(found: true, drops: result, unresolved: unresolved.sorted())
    }

    private static func lootName(_ identifier: String) -> String {
        ResourceIdentifier(identifier).path.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static func lootCondition(_ value: [String: Any], depth: Int) throws -> String {
        guard depth < 16 else { throw WorldError.invalid("Loot condition nesting exceeds 16 levels") }
        let id = value["condition"] as? String ?? "unknown condition"
        switch id {
        case "minecraft:killed_by_player": return "Killed by a player"
        case "minecraft:survives_explosion": return "Survives the explosion"
        case "minecraft:random_chance":
            if let chance = value["chance"] as? Double, chance.isFinite, (0...1).contains(chance) { return String(format: "%g%% chance", chance * 100) }
        case "minecraft:random_chance_with_enchanted_bonus": return "Chance depends on enchantments"
        case "minecraft:match_tool":
            let predicate = value["predicate"] as? [String: Any] ?? [:]
            var rules: [String] = []
            let items = predicate["items"] as? [String] ?? (predicate["items"] as? String).map { [$0] } ?? []
            if !items.isEmpty { rules.append("Tool: " + items.map(lootName).joined(separator: " or ")) }
            let predicates = predicate["predicates"] as? [String: Any]
            let enchantments = (predicates?["minecraft:enchantments"] ?? predicate["enchantments"]) as? [[String: Any]] ?? []
            for enchantment in enchantments {
                let ids =
                    enchantment["enchantments"] as? [String] ?? (enchantment["enchantments"] as? String).map { [$0] } ?? (enchantment["enchantment"] as? String)
                    .map { [$0] } ?? []
                if !ids.isEmpty { rules.append("Enchantment: " + ids.map(lootName).joined(separator: " or ")) }
            }
            return rules.isEmpty ? "Requires matching tool and enchantment conditions" : rules.joined(separator: " · ")
        case "minecraft:entity_properties":
            let subject =
                ["this": "Entity", "attacker": "Killer", "direct_attacker": "Direct attacker", "attacking_player": "Attacking player"][
                    value["entity"] as? String ?? "this"] ?? "Entity"
            if let predicate = value["predicate"] as? [String: Any], let flags = predicate["flags"] as? [String: Any], let fire = flags["is_on_fire"] as? Bool {
                return fire ? subject + " is on fire" : subject + " is not on fire"
            }
            if let predicate = value["predicate"] as? [String: Any], let type = predicate["type"] as? String {
                return subject + ": " + lootName(type)
            }
            return "Requires matching " + subject.lowercased() + " properties"
        case "minecraft:block_state_property": return "Requires matching block states"
        case "minecraft:table_bonus": return "Chance depends on the tool enchantment level"
        case "minecraft:inverted":
            if let term = value["term"] as? [String: Any] { return "Not: " + (try lootCondition(term, depth: depth + 1)) }
        case "minecraft:any_of", "minecraft:all_of":
            if let terms = value["terms"] as? [[String: Any]], terms.count <= 64 {
                return try terms.map { try lootCondition($0, depth: depth + 1) }.joined(separator: id == "minecraft:any_of" ? " or " : " and ")
            }
        default: break
        }
        return "Loot condition: " + ResourceIdentifier(id).path.replacingOccurrences(of: "_", with: " ")
    }

    package static func recipe(_ root: [String: Any], id: String) throws -> Recipe? {
        guard let type = root["type"] as? String else { return nil }
        let result = root["result"] as? [String: Any]
        guard let output = root["result"] as? String ?? result?["id"] as? String ?? result?["item"] as? String else { return nil }
        func ingredient(_ raw: Any?) -> Ingredient? {
            func name(_ value: Any) -> String? {
                if let text = value as? String { return text }
                guard let object = value as? [String: Any] else { return nil }
                if let tag = object["tag"] as? String { return "#" + tag }
                return object["item"] as? String ?? object["id"] as? String
            }
            guard let raw else { return nil }
            let names = (raw as? [Any] ?? [raw]).compactMap(name)
            return names.isEmpty ? nil : Ingredient(alternatives: names)
        }
        var grid = [Ingredient?](repeating: nil, count: 9)
        if let rows = root["pattern"] as? [String], let key = root["key"] as? [String: Any] {
            guard rows.count <= 3, rows.allSatisfy({ $0.count <= 3 }) else { throw WorldError.invalid("Recipe grid exceeds 3 × 3") }
            for (y, row) in rows.enumerated() {
                for (x, symbol) in row.enumerated() where symbol != " " {
                    guard let item = ingredient(key[String(symbol)]) else { throw WorldError.invalid("Recipe contains an unknown ingredient") }
                    grid[x + y * 3] = item
                }
            }
        } else {
            let items = root["ingredients"] as? [Any] ?? root["ingredient"].map { [$0] } ?? []
            guard !items.isEmpty else { return nil }
            guard items.count <= 9 else { throw WorldError.invalid("Recipe contains too many ingredients") }
            for (index, item) in items.enumerated() {
                guard let value = ingredient(item) else { throw WorldError.invalid("Recipe contains an unknown ingredient") }
                grid[index] = value
            }
        }
        let method = ResourceIdentifier(type).path.replacingOccurrences(of: "crafting_", with: "").replacingOccurrences(of: "_", with: " ").capitalized
        return Recipe(
            id: id, method: method, grid: grid, result: ResourceIdentifier(output).identifier,
            count: max(1, result?["count"] as? Int ?? 1), ticks: root["cookingtime"] as? Int)
    }
}
