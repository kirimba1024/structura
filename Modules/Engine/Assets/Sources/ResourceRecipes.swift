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
        package var itemDataRules: [String] = []
        package var outcome: Outcome?
    }
    package struct Outcome: Sendable, Hashable {
        package let chances: [Double]
        package let repeatedBaseAmount: ClosedRange<Int>?

        package var chanceText: String {
            let values = chances.map { LootChance.percent(Float($0)) }
            if values.allSatisfy({ $0 == values[0] }) { return "Chance of at least one: " + values[0] }
            return "Chance of at least one: "
                + zip(["No Looting", "I", "II", "III"], values).map { label, value in label + " " + value }.joined(separator: " · ")
        }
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
        var ruleSteps = 0
        func checkRules() throws {
            try check()
            ruleSteps += 1
            guard ruleSteps <= 16_384 else { throw WorldError.invalid("Loot rules exceed 16384 work steps") }
        }
        func functions(_ object: [String: Any]) throws -> [[String: Any]] {
            guard let raw = object["functions"] else { return [] }
            guard let values = raw as? [[String: Any]], values.count <= 64 else { throw WorldError.invalid("Loot functions are invalid or exceed 64 entries") }
            return values
        }
        func item(_ identifier: String, rules: [String], effects: [[String: Any]], rolls: [LootCount], draws: LootDraws?) throws {
            var outcomes = [Drop(identifier: ResourceIdentifier(identifier).identifier, conditions: rules, rolls: rolls)]
            var draws = draws
            for effect in effects {
                try check()
                guard !outcomes.isEmpty else { break }
                let type = effect["function"] as? String ?? "unknown function"
                let predicate = try LootCondition.read(effect, check: checkRules)
                if predicate.isNever { continue }
                let terms = try predicate.rules(check: checkRules)
                let condition: String?
                switch terms.count {
                case 0: condition = nil
                case 1: condition = terms[0]
                default: condition = "(" + terms.joined(separator: " and ") + ")"
                }
                if let rule = try LootItemRule.read(effect, check: checkRules) {
                    let detail = condition.map { "If " + $0 + ": " + rule } ?? rule
                    for index in outcomes.indices {
                        try checkRules()
                        let value = outcomes[index]
                        let bytes = (value.conditions + value.itemDataRules).reduce(detail.utf8.count) { $0 + $1.utf8.count }
                        guard value.itemDataRules.count < 128, bytes <= 16_384 else {
                            throw WorldError.invalid("Loot item data rules exceed 128 entries or 16384 text bytes")
                        }
                        outcomes[index].itemDataRules.append(detail)
                    }
                    continue
                }
                var next: [Drop] = []
                for value in outcomes {
                    try check()
                    if let amount = try value.amount.applying(effect, check: checkRules) {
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
                                    identifier: value.identifier, conditions: value.conditions + ["Not: " + condition], amount: value.amount,
                                    rolls: value.rolls,
                                    itemDataRules: value.itemDataRules
                                ))
                        }
                        next.append(
                            Drop(
                                identifier: value.identifier, conditions: value.conditions + (condition.map { [$0] } ?? []), amount: amount, rolls: value.rolls,
                                itemDataRules: value.itemDataRules)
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
                    if let outputs, outputs.isEmpty || (outputs == [value.identifier] && value.itemDataRules.isEmpty) {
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
                            Drop(
                                identifier: value.identifier, conditions: value.conditions + ["Not: " + condition], amount: value.amount, rolls: value.rolls,
                                itemDataRules: value.itemDataRules))
                    }
                    if let outputs {
                        if outputs.count > 1 {
                            unresolved.insert("Multiple smelting recipe results · " + value.identifier)
                            draws = nil
                        }
                        var cookedAmount = value.amount
                        var cookedRules = value.itemDataRules
                        if !cookedRules.isEmpty { cookedRules.append("Smelting replaces prior item data with recipe result data.") }
                        if emptyInput {
                            next.append(
                                Drop(
                                    identifier: value.identifier, conditions: value.conditions + (condition.map { [$0] } ?? []),
                                    amount: LootCount(range: 0...0), rolls: value.rolls, itemDataRules: value.itemDataRules))
                            cookedAmount = value.amount.nonempty()
                        }
                        for output in outputs {
                            next.append(
                                Drop(
                                    identifier: ResourceIdentifier(output).identifier, conditions: value.conditions + (condition.map { [$0] } ?? []),
                                    amount: cookedAmount, rolls: value.rolls, itemDataRules: cookedRules))
                        }
                    } else {
                        unresolved.insert(type + " · " + value.identifier)
                    }
                }
                guard next.count <= 4096 else { throw WorldError.invalid("Loot functions exceed 4096 possible outcomes") }
                outcomes = next
            }
            let noItem = try draws.flatMap { _ in try LootCount.noItemChances(effects, check: checkRules) }
            for outcome in outcomes {
                try check()
                guard outcome.amount.canProduceItems, outcome.rolls.allSatisfy(\.canProduceItems) else { continue }
                guard outcome.conditions.count <= 128, outcome.itemDataRules.count <= 128,
                    (outcome.conditions + outcome.itemDataRules).reduce(0, { $0 + $1.utf8.count }) <= 16_384
                else {
                    throw WorldError.invalid("A loot path exceeds 128 conditions, 128 item data rules or 16384 text bytes")
                }
                var seen = Set<String>()
                let drop = Drop(
                    identifier: outcome.identifier, conditions: outcome.conditions.filter { seen.insert($0).inserted }, amount: outcome.amount,
                    rolls: outcome.rolls, itemDataRules: outcome.itemDataRules,
                    outcome: noItem.flatMap { draws?.outcome(noItem: $0, amount: outcome.amount.range) })
                if seenDrops.insert(drop).inserted { result.append(drop) }
                guard result.count <= 4096 else { throw WorldError.invalid("Loot table exceeds 4096 possible outcomes") }
            }
        }
        func tag(_ identifier: String, items: inout [String], depth: Int, active: Set<String>, required: Bool = true) throws -> Bool {
            try check()
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            let id = ResourceIdentifier(identifier).identifier
            let key = "tag:" + id
            guard !active.contains(key) else {
                unresolved.insert("Cyclic item tag · " + id)
                return false
            }
            guard let root = try tags(id) else {
                if required { unresolved.insert("Missing item tag · " + id) }
                return !required
            }
            guard let values = root["values"] as? [Any], values.count <= 4096 else { throw WorldError.invalid("Loot item tag values are invalid") }
            var complete = true
            for value in values {
                try check()
                visited += 1
                guard visited <= 4096 else { throw WorldError.invalid("Loot table contains too many entries") }
                let fields = value as? [String: Any]
                guard let name = value as? String ?? fields?["id"] as? String else { throw WorldError.invalid("Loot item tag member is invalid") }
                if name.hasPrefix("#") {
                    let resolved = try tag(
                        String(name.dropFirst()), items: &items, depth: depth + 1, active: active.union([key]), required: fields?["required"] as? Bool ?? true)
                    complete = complete && resolved
                } else {
                    guard items.count < 4096 else { throw WorldError.invalid("Loot item tag exceeds 4096 members") }
                    items.append(ResourceIdentifier(name).identifier)
                }
            }
            return complete
        }
        func entry(
            _ value: [String: Any], inherited: [String], effects: [[String: Any]], rolls: [LootCount], draws: LootDraws?, depth: Int, active: Set<String>
        ) throws -> LootCondition {
            try checkRules()
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            visited += 1
            guard visited <= 4096 else { throw WorldError.invalid("Loot table contains too many entries") }
            let predicate = try LootCondition.read(value, check: checkRules)
            if predicate.isNever { return predicate }
            let rules = inherited + (try predicate.rules(check: checkRules))
            let draws = draws?.requiring(predicate)
            let effects = try functions(value) + effects
            guard rules.count <= 128, rules.reduce(0, { $0 + $1.utf8.count }) <= 16_384 else {
                throw WorldError.invalid("A loot path exceeds 128 conditions or 16384 text bytes")
            }
            guard effects.count <= 128 else { throw WorldError.invalid("A loot path exceeds 128 functions") }
            let type = value["type"] as? String ?? "unknown entry"
            guard type.utf8.count <= 256 else { throw WorldError.invalid("Loot entry type exceeds 256 bytes") }
            switch type {
            case "minecraft:item":
                if let id = value["name"] as? String {
                    try item(id, rules: rules, effects: effects, rolls: rolls, draws: draws)
                } else {
                    unresolved.insert("Loot item has no readable identifier")
                    return .all([predicate, .rule("Previous item entry expansion is unknown")])
                }
            case "minecraft:tag":
                if let id = value["name"] as? String {
                    var values: [String] = []
                    let complete = try tag(id, items: &values, depth: depth + 1, active: active)
                    var seen = Set<String>()
                    let members = values.filter { seen.insert($0).inserted }
                    let selection = complete ? draws : nil
                    if !members.isEmpty {
                        let selection = value["expand"] as? Bool == true ? selection?.pickingOne(of: members.count) : selection
                        for member in members { try item(member, rules: rules, effects: effects, rolls: rolls, draws: selection) }
                    }
                } else {
                    unresolved.insert("Loot item tag has no readable identifier")
                    return .all([predicate, .rule("Previous tag entry expansion is unknown")])
                }
            case "minecraft:loot_table":
                if let inline = value["value"] as? [String: Any] {
                    try table(inline, inherited: rules, effects: effects, rolls: rolls, draws: draws, depth: depth + 1, active: active)
                } else if let name = value["value"] as? String ?? value["name"] as? String {
                    let id = ResourceIdentifier(name).identifier
                    let key = "table:" + id
                    if active.contains(key) {
                        unresolved.insert("Cyclic loot table · " + id)
                    } else if let root = try tables(id) {
                        try table(root, inherited: rules, effects: effects, rolls: rolls, draws: draws, depth: depth + 1, active: active.union([key]))
                    } else {
                        unresolved.insert("Missing loot table · " + id)
                    }
                } else {
                    unresolved.insert("Loot table reference has no readable value")
                    return .all([predicate, .rule("Previous table entry expansion is unknown")])
                }
            case "minecraft:empty": break
            case "minecraft:alternatives", "minecraft:sequence", "minecraft:group":
                guard let children = value["children"] as? [[String: Any]], children.count <= 4096 else {
                    throw WorldError.invalid("Loot entry children are invalid or exceed 4096 entries")
                }
                var success = LootCondition.constant(type != "minecraft:alternatives")
                for child in children {
                    let preceding: LootCondition
                    switch type {
                    case "minecraft:alternatives": preceding = success.negated
                    case "minecraft:sequence": preceding = success
                    default: preceding = .constant(true)
                    }
                    if preceding.isNever { break }
                    let childResult = try entry(
                        child, inherited: rules + preceding.rules(check: checkRules), effects: effects, rolls: rolls, draws: nil, depth: depth + 1,
                        active: active)
                    if type == "minecraft:alternatives" {
                        success = .any([success, childResult])
                    } else if type == "minecraft:sequence" {
                        success = .all([success, childResult])
                    } else if children.count == 1 {
                        success = childResult
                    }
                }
                return .all([predicate, success])
            case "minecraft:dynamic": unresolved.insert(type + (value["name"].map { " · \($0)" } ?? ""))
            default:
                unresolved.insert(type + (value["name"].map { " · \($0)" } ?? ""))
                return .all([predicate, .rule("Previous " + type + " entry expanded")])
            }
            return predicate
        }
        func table(
            _ root: [String: Any], inherited: [String], effects: [[String: Any]], rolls: [LootCount], draws: LootDraws?, depth: Int, active: Set<String>
        ) throws {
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
                let predicate = try LootCondition.read(pool, check: checkRules)
                if predicate.isNever { continue }
                let rules = inherited + (try predicate.rules(check: checkRules))
                let count = try LootCount.rolls(pool, check: checkRules)
                let pathRolls = count.range == 1...1 && count.adjustments.isEmpty ? rolls : rolls + [count]
                let effects = try functions(pool) + effects
                let selection = try draws.flatMap { _ in try LootDraws.Pool(pool, entries: values, condition: predicate, check: checkRules) }
                for (index, value) in values.enumerated() {
                    let path = selection.flatMap { draws?.choosing(in: $0, index: index) }
                    _ = try entry(value, inherited: rules, effects: effects, rolls: pathRolls, draws: path, depth: depth, active: active)
                }
            }
        }
        let draws = root["type"] as? String == "minecraft:entity" ? LootDraws() : nil
        try table(root, inherited: [], effects: [], rolls: [], draws: draws, depth: 0, active: [])
        return Loot(found: true, drops: result, unresolved: unresolved.sorted())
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
