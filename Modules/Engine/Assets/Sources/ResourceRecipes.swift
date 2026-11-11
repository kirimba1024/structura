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
    private struct Cache {
        var values: [String: [Recipe]] = [:]
        var order: [String] = []
        var drops: [String: [String]] = [:]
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
        let key = identifier + (entity ? "/entity" : "/block")
        if let ready = cache.withLock({ $0.drops[key] }) { return ready }
        guard let first = archives.first else { return [] }
        let id = ResourceIdentifier(identifier)
        let archive = try ZipArchive(url: first, packs: Array(archives.dropFirst()))
        let suffix = (entity ? "entities/" : "blocks/") + id.path + ".json"
        var result: [String] = []
        for folder in ["loot_table/", "loot_tables/"] {
            try check()
            guard let data = try archive.read("data/" + id.namespace + "/" + folder + suffix) else { continue }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw WorldError.invalid("Loot table is not an object") }
            result = try Self.drops(root, check: check)
            break
        }
        cache.withLock {
            $0.drops[key] = result
            $0.dropOrder.removeAll { $0 == key }
            $0.dropOrder.append(key)
            while $0.dropOrder.count > 32 { $0.drops[$0.dropOrder.removeFirst()] = nil }
        }
        return result
    }

    package static func drops(_ root: [String: Any], check: () throws -> Void = {}) throws -> [String] {
        var result: Set<String> = []
        var visited = 0
        func entries(_ values: [[String: Any]], depth: Int) throws {
            guard depth < 32 else { throw WorldError.invalid("Loot table nesting exceeds 32 levels") }
            for entry in values {
                try check()
                visited += 1
                guard visited <= 4096 else { throw WorldError.invalid("Loot table contains too many entries") }
                if entry["type"] as? String == "minecraft:item", let id = entry["name"] as? String { result.insert(ResourceIdentifier(id).identifier) }
                if let children = entry["children"] as? [[String: Any]] { try entries(children, depth: depth + 1) }
            }
        }
        for pool in root["pools"] as? [[String: Any]] ?? [] { try entries(pool["entries"] as? [[String: Any]] ?? [], depth: 0) }
        return result.sorted()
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
