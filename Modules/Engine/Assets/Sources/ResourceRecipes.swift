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
        package var amount = LootCount()
        package var rolls: [LootCount] = []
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
        var smelting: [String: [String]]?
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
                try Self.loot(
                    root, tables: { try read($0, tag: false) }, tags: { try read($0, tag: true) },
                    smelting: { try smelting($0, archive: archive, tags: { try read($0, tag: true) }, check: check) }, check: check)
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

    private func smelting(
        _ identifier: String, archive: ZipArchive, tags: (String) throws -> [String: Any]?, check: @Sendable () throws -> Void
    ) throws -> [String] {
        try check()
        if let ready = cache.withLock({ $0.smelting }) { return ready[identifier] ?? [] }
        let paths = archive.entries.keys.filter { path in
            let components = path.split(separator: "/")
            return components.count >= 4 && components[0] == "data" && (components[2] == "recipe" || components[2] == "recipes") && path.hasSuffix(".json")
        }.sorted()
        guard paths.count <= 8192 else { throw WorldError.invalid("Smelting lookup exceeds 8192 recipes") }
        var bytes = 0
        var stored = 0
        var index: [String: Set<String>] = [:]
        for path in paths {
            try check()
            guard let data = try archive.read(path, limit: 1 << 20) else { continue }
            bytes += data.count
            guard bytes <= 8 << 20 else { throw WorldError.invalid("Smelting recipes exceed 8 MiB") }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let type = root["type"] as? String else {
                throw WorldError.invalid("Smelting lookup found an unreadable recipe: " + path)
            }
            guard type == "minecraft:smelting" else { continue }
            guard let recipe = try Self.recipe(root, id: path) else { throw WorldError.invalid("Smelting recipe is incomplete: " + path) }
            for ingredient in recipe.grid.compactMap({ $0 }).flatMap(\.alternatives) {
                let inputs: [String]
                if ingredient.hasPrefix("#") {
                    let value = try Self.loot(
                        ["pools": [["entries": [["type": "minecraft:tag", "name": String(ingredient.dropFirst())]]]]], tags: tags, check: check)
                    guard value.unresolved.isEmpty else { throw WorldError.invalid("Smelting ingredient tag is unavailable: " + ingredient) }
                    inputs = value.drops.map(\.identifier)
                } else {
                    inputs = [ResourceIdentifier(ingredient).identifier]
                }
                for input in inputs {
                    try check()
                    if index[input]?.contains(recipe.result) == true { continue }
                    let newInput = index[input] == nil
                    guard !newInput || index.count < 4096 else { throw WorldError.invalid("Smelting lookup exceeds 4096 ingredients") }
                    let added = recipe.result.utf8.count + (newInput ? input.utf8.count : 0)
                    guard added <= (256 << 10) - stored else { throw WorldError.invalid("Smelting lookup exceeds 256 KiB") }
                    stored += added
                    index[input, default: []].insert(recipe.result)
                }
            }
        }
        let ready = index.mapValues { $0.sorted() }
        try check()
        cache.withLock { $0.smelting = ready }
        return ready[identifier] ?? []
    }

    package static func loot(
        _ root: [String: Any], tables: (String) throws -> [String: Any]? = { _ in nil }, tags: (String) throws -> [String: Any]? = { _ in nil },
        smelting: (String) throws -> [String]? = { _ in nil },
        check: () throws -> Void = {}
    ) throws -> Loot {
        var result: [Drop] = []
        var seenDrops = Set<Drop>()
        var unresolved = Set<String>()
        var visited = 0
        var amountSteps = 0
        func checkAmount() throws {
            try check()
            amountSteps += 1
            guard amountSteps <= 16_384 else { throw WorldError.invalid("Loot amounts exceed 16384 work steps") }
        }
        func conditions(_ object: [String: Any]) throws -> [String] {
            guard let raw = object["conditions"] else { return [] }
            guard let values = raw as? [[String: Any]], values.count <= 64 else { throw WorldError.invalid("Loot conditions are invalid or exceed 64 entries") }
            return try values.map { try lootCondition($0, depth: 0) }
        }
        func functions(_ object: [String: Any]) throws -> [[String: Any]] {
            guard let raw = object["functions"] else { return [] }
            guard let values = raw as? [[String: Any]], values.count <= 64 else { throw WorldError.invalid("Loot functions are invalid or exceed 64 entries") }
            return values
        }
        func item(_ identifier: String, rules: [String], effects: [[String: Any]], rolls: [LootCount]) throws {
            let metadata: Set<String> = [
                "minecraft:set_potion", "minecraft:set_ominous_bottle_amplifier", "minecraft:copy_components", "minecraft:copy_state",
                "minecraft:set_components", "minecraft:set_damage", "minecraft:set_name", "minecraft:set_instrument", "minecraft:set_stew_effect",
                "minecraft:set_nbt", "minecraft:copy_nbt", "minecraft:copy_name",
            ]
            var outcomes = [Drop(identifier: ResourceIdentifier(identifier).identifier, conditions: rules, rolls: rolls)]
            for effect in effects {
                try check()
                guard !outcomes.isEmpty else { break }
                let type = effect["function"] as? String ?? "unknown function"
                if metadata.contains(type) { continue }
                let terms = try conditions(effect)
                let condition: String?
                switch terms.count {
                case 0: condition = nil
                case 1: condition = terms[0]
                default: condition = "(" + terms.joined(separator: " and ") + ")"
                }
                var next: [Drop] = []
                for value in outcomes {
                    try check()
                    if let amount = try value.amount.applying(effect, check: checkAmount) {
                        if amount == value.amount {
                            guard next.count < 4096 else { throw WorldError.invalid("Loot functions exceed 4096 possible outcomes") }
                            next.append(value)
                            continue
                        }
                        guard next.count <= 4096 - (condition == nil ? 1 : 2) else {
                            throw WorldError.invalid("Loot functions exceed 4096 possible outcomes")
                        }
                        if let condition {
                            next.append(
                                Drop(
                                    identifier: value.identifier, conditions: value.conditions + ["Not: " + condition], amount: value.amount, rolls: value.rolls
                                ))
                        }
                        next.append(
                            Drop(
                                identifier: value.identifier, conditions: value.conditions + (condition.map { [$0] } ?? []), amount: amount, rolls: value.rolls)
                        )
                        continue
                    }
                    let emptyOnly = type == "minecraft:furnace_smelt" && value.amount.range?.upperBound == 0 && !value.amount.canProduceItems
                    if emptyOnly {
                        guard next.count < 4096 else { throw WorldError.invalid("Loot functions exceed 4096 possible outcomes") }
                        next.append(value)
                        continue
                    }
                    let outputs = try type == "minecraft:furnace_smelt" ? smelting(value.identifier) : nil
                    if let outputs, outputs.isEmpty || outputs == [value.identifier] {
                        guard next.count < 4096 else { throw WorldError.invalid("Loot functions exceed 4096 possible outcomes") }
                        next.append(value)
                        continue
                    }
                    let emptyInput = type == "minecraft:furnace_smelt" && (value.amount.range?.lowerBound ?? 0) == 0
                    guard (outputs?.count ?? 0) + (condition == nil ? 0 : 1) + (emptyInput && outputs != nil ? 1 : 0) <= 4096 - next.count else {
                        throw WorldError.invalid("Loot functions exceed 4096 possible outcomes")
                    }
                    if let condition {
                        next.append(
                            Drop(identifier: value.identifier, conditions: value.conditions + ["Not: " + condition], amount: value.amount, rolls: value.rolls))
                    }
                    if let outputs {
                        if outputs.count > 1 { unresolved.insert("Multiple smelting recipe results · " + value.identifier) }
                        var cookedAmount = value.amount
                        if emptyInput {
                            next.append(
                                Drop(
                                    identifier: value.identifier, conditions: value.conditions + (condition.map { [$0] } ?? []),
                                    amount: LootCount(range: 0...0), rolls: value.rolls))
                            cookedAmount.range = value.amount.range.flatMap { $0.upperBound > 0 ? 1...$0.upperBound : nil }
                        }
                        for output in outputs {
                            next.append(
                                Drop(
                                    identifier: ResourceIdentifier(output).identifier, conditions: value.conditions + (condition.map { [$0] } ?? []),
                                    amount: cookedAmount, rolls: value.rolls))
                        }
                    } else {
                        unresolved.insert(type + " · " + value.identifier)
                    }
                }
                guard next.count <= 4096 else { throw WorldError.invalid("Loot functions exceed 4096 possible outcomes") }
                outcomes = next
            }
            for outcome in outcomes {
                try check()
                guard outcome.amount.canProduceItems, outcome.rolls.allSatisfy(\.canProduceItems) else { continue }
                guard outcome.conditions.count <= 128 else { throw WorldError.invalid("A loot path exceeds 128 conditions") }
                var seen = Set<String>()
                let drop = Drop(
                    identifier: outcome.identifier, conditions: outcome.conditions.filter { seen.insert($0).inserted }, amount: outcome.amount,
                    rolls: outcome.rolls)
                if seenDrops.insert(drop).inserted { result.append(drop) }
                guard result.count <= 4096 else { throw WorldError.invalid("Loot table exceeds 4096 possible outcomes") }
            }
        }
        func tag(
            _ identifier: String, rules: [String], effects: [[String: Any]], rolls: [LootCount], depth: Int, active: Set<String>, required: Bool = true
        ) throws {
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
                        String(name.dropFirst()), rules: rules, effects: effects, rolls: rolls, depth: depth + 1, active: active.union([key]),
                        required: fields?["required"] as? Bool ?? true)
                } else {
                    try item(name, rules: rules, effects: effects, rolls: rolls)
                }
            }
        }
        func entries(_ values: [[String: Any]], inherited: [String], effects: [[String: Any]], rolls: [LootCount], depth: Int, active: Set<String>) throws {
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            for entry in values {
                try check()
                visited += 1
                guard visited <= 4096 else { throw WorldError.invalid("Loot table contains too many entries") }
                let rules = inherited + (try conditions(entry))
                let effects = try functions(entry) + effects
                guard rules.count <= 128 else { throw WorldError.invalid("A loot path exceeds 128 conditions") }
                guard effects.count <= 128 else { throw WorldError.invalid("A loot path exceeds 128 functions") }
                let type = entry["type"] as? String ?? "unknown entry"
                if type == "minecraft:item", let id = entry["name"] as? String {
                    try item(id, rules: rules, effects: effects, rolls: rolls)
                } else if type == "minecraft:tag", let id = entry["name"] as? String {
                    try tag(id, rules: rules, effects: effects, rolls: rolls, depth: depth + 1, active: active)
                } else if type == "minecraft:loot_table" {
                    if let inline = entry["value"] as? [String: Any] {
                        try table(inline, inherited: rules, effects: effects, rolls: rolls, depth: depth + 1, active: active)
                    } else if let name = entry["value"] as? String ?? entry["name"] as? String {
                        let id = ResourceIdentifier(name).identifier
                        let key = "table:" + id
                        if active.contains(key) {
                            unresolved.insert("Cyclic loot table · " + id)
                        } else if let root = try tables(id) {
                            try table(root, inherited: rules, effects: effects, rolls: rolls, depth: depth + 1, active: active.union([key]))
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
                        try entries([child], inherited: rules + preceding, effects: effects, rolls: rolls, depth: depth + 1, active: active)
                    }
                }
            }
        }
        func table(_ root: [String: Any], inherited: [String], effects: [[String: Any]], rolls: [LootCount], depth: Int, active: Set<String>) throws {
            try check()
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            let effects = try functions(root) + effects
            guard effects.count <= 128 else { throw WorldError.invalid("A loot path exceeds 128 functions") }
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
                let count = try LootCount.rolls(pool, check: checkAmount)
                let pathRolls = count.range == 1...1 && count.adjustments.isEmpty ? rolls : rolls + [count]
                try entries(values, inherited: inherited + conditions(pool), effects: functions(pool) + effects, rolls: pathRolls, depth: depth, active: active)
            }
        }
        try table(root, inherited: [], effects: [], rolls: [], depth: 0, active: [])
        return Loot(found: true, drops: result, unresolved: unresolved.sorted())
    }

    private static func lootName(_ identifier: String) -> String {
        ResourceIdentifier(identifier).path.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static func lootEnchantments(_ predicate: [String: Any]) -> [String] {
        let predicates = predicate["predicates"] as? [String: Any]
        let enchantments = (predicates?["minecraft:enchantments"] ?? predicate["enchantments"]) as? [[String: Any]] ?? []
        return enchantments.flatMap { value in
            value["enchantments"] as? [String] ?? (value["enchantments"] as? String).map { [$0] }
                ?? (value["enchantment"] as? String).map { [$0] } ?? []
        }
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
            let enchantments = lootEnchantments(predicate)
            if !enchantments.isEmpty { rules.append("Enchantment: " + enchantments.map(lootName).joined(separator: " or ")) }
            return rules.isEmpty ? "Requires matching tool and enchantment conditions" : rules.joined(separator: " · ")
        case "minecraft:entity_properties":
            let subject =
                ["this": "Entity", "attacker": "Killer", "direct_attacker": "Direct attacker", "attacking_player": "Attacking player"][
                    value["entity"] as? String ?? "this"] ?? "Entity"
            if let predicate = value["predicate"] as? [String: Any] {
                var rules: [String] = []
                if let flags = predicate["flags"] as? [String: Any], let fire = flags["is_on_fire"] as? Bool {
                    rules.append(fire ? subject + " is on fire" : subject + " is not on fire")
                }
                if let type = predicate["type"] as? String { rules.append(subject + ": " + lootName(type)) }
                if let equipment = predicate["equipment"] as? [String: [String: Any]] {
                    for (slot, stack) in equipment.sorted(by: { $0.key < $1.key }) {
                        let names = ["mainhand": "main hand", "offhand": "off hand"][slot] ?? slot
                        for enchantment in lootEnchantments(stack) {
                            rules.append(subject + " " + names + " enchantment: " + lootName(enchantment))
                        }
                    }
                }
                if !rules.isEmpty { return rules.count == 1 ? rules[0] : "(" + rules.joined(separator: " and ") + ")" }
            }
            return "Requires matching " + subject.lowercased() + " properties"
        case "minecraft:block_state_property": return "Requires matching block states"
        case "minecraft:table_bonus": return "Chance depends on the tool enchantment level"
        case "minecraft:inverted":
            if let term = value["term"] as? [String: Any] { return "Not: " + (try lootCondition(term, depth: depth + 1)) }
        case "minecraft:any_of", "minecraft:all_of":
            if let terms = value["terms"] as? [[String: Any]], terms.count <= 64 {
                return "(" + (try terms.map { try lootCondition($0, depth: depth + 1) }.joined(separator: id == "minecraft:any_of" ? " or " : " and ")) + ")"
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
