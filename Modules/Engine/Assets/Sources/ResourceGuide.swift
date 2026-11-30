import Formats
import Foundation
import Minecraft

package struct ResourceGuide: Sendable {
    package enum Coverage: Sendable { case clientResources, bundledBlocks, bundledWiki }
    package struct Entry: Identifiable, Sendable {
        package let id: String
        package let name: String
        package let kinds: Set<String>
        package let description: String
        package let tags: [String]
        private let kindTags: [String: [String]]
        package let properties: [String: [String]]
        package let groupDescription: String?
        package let stateCatalogVersion: String?
        package let facts: [ResourceKnowledge.Fact]
        package let source: URL?
        package let aliases: [String]
        package let kindNames: [String: String]

        package init(
            id: String, name: String, kinds: Set<String>, description: String, tags: [String], properties: [String: [String]], groupDescription: String? = nil,
            stateCatalogVersion: String? = nil, facts: [ResourceKnowledge.Fact] = [], source: URL? = nil, aliases: [String] = [],
            kindNames: [String: String] = [:], kindTags: [String: [String]]? = nil
        ) {
            self.id = id
            self.name = name
            self.kinds = kinds
            self.description = description
            self.kindTags = kindTags ?? Dictionary(uniqueKeysWithValues: kinds.map { ($0, tags) })
            self.tags = Set(self.kindTags.values.joined()).sorted()
            self.properties = properties
            self.groupDescription = groupDescription
            self.facts = facts + ResourceKnowledge.facts(tags: self.tags, properties: properties)
            self.source = source
            self.stateCatalogVersion = stateCatalogVersion
            self.aliases = aliases
            self.kindNames = kindNames
        }

        package func name(for kind: String) -> String { kindNames[kind] ?? name }
        package func tags(for kind: String) -> [String] { kindTags[kind] ?? [] }

        package func kinds(named name: String) -> Set<String> {
            let query = ResourceGuide.normalized(name)
            return Set(kinds.filter { ResourceGuide.normalized(self.name(for: $0)) == query })
        }

        package var summary: String {
            description.isEmpty ? groupDescription ?? ResourceKnowledge.summary(name: name, kinds: kinds, properties: properties) : description
        }

        package var wiki: URL? {
            guard ResourceIdentifier(id).namespace == "minecraft" else { return nil }
            let title = name.replacingOccurrences(of: " ", with: "_")
            return URL(string: "https://minecraft.wiki/w/" + title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)
        }
    }
    package let entries: [Entry]
    package let recipes: ResourceRecipes?
    package let coverage: Coverage
    package let issues: [String]
    private let indices: [String: Int]
    private struct SearchEntry: Sendable {
        let index: Int
        let names: [String]
        let id: String
        let path: String
        let primary: String
        let tags: [String]
        let information: String
    }
    private let searchEntries: [SearchEntry]
    private static let commonBlocks = Dictionary(
        uniqueKeysWithValues: ["stone", "dirt", "grass_block", "cobblestone", "oak_planks"].enumerated().map { ("minecraft:" + $0.element, $0.offset) })
    package static let catalog: Result<Self, Error> = Result {
        let catalog = try BlockCatalog.shared.get()
        return Self(
            entries: catalog.blocks.map { id, block in
                Entry(
                    id: id, name: id.minecraftPath.split(separator: "_").map { $0.capitalized }.joined(separator: " "),
                    kinds: ["block"], description: "", tags: [], properties: block.properties, stateCatalogVersion: catalog.version)
            }, coverage: .bundledBlocks)
    }

    package init(entries: [Entry], recipes: ResourceRecipes? = nil, coverage: Coverage = .clientResources, issues: [String] = []) {
        self.recipes = recipes
        self.coverage = coverage
        self.issues = issues
        self.entries = entries.sorted {
            (Self.commonBlocks[$0.id] ?? Int.max, $0.name, $0.id) < (Self.commonBlocks[$1.id] ?? Int.max, $1.name, $1.id)
        }
        indices = Dictionary(uniqueKeysWithValues: self.entries.enumerated().map { ($0.element.id, $0.offset) })
        searchEntries = self.entries.enumerated().map { index, entry in
            let names = Set(([entry.name] + Array(entry.kindNames.values)).map(Self.normalized)).sorted()
            let id = Self.normalized(entry.id)
            return SearchEntry(
                index: index, names: names, id: id, path: Self.normalized(entry.id.minecraftPath),
                primary: Self.normalized((names + [id] + entry.aliases).joined(separator: " ")), tags: entry.tags.map { $0.lowercased() },
                information: Self.normalized(
                    ([entry.summary, entry.groupDescription ?? ""] + entry.facts.map { $0.title + " " + $0.text } + entry.tags
                        + entry.properties.keys.sorted().map {
                            $0 + " " + entry.properties[$0]!.joined(separator: " ")
                        }).joined(separator: " ")))
        }
    }

    package func entry(_ identifier: String) -> Entry? { indices[ResourceIdentifier(identifier).identifier].map { entries[$0] } }

    package func search(_ query: String, kind: String? = nil, limit: Int = 8, accepts: (Entry) -> Bool = { _ in true }) -> [Entry] {
        guard limit > 0 else { return [] }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let tags = terms.filter { $0.hasPrefix("#") }.map { String($0.dropFirst()) }
        let query = Self.normalized(terms.filter { !$0.hasPrefix("#") }.joined(separator: " "))
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return searchEntries.compactMap { entry -> (index: Int, rank: Int)? in
            if let kind, !entries[entry.index].kinds.contains(kind) { return nil }
            let matchingTags = kind.map { entries[entry.index].tags(for: $0) } ?? entry.tags
            guard
                tags.allSatisfy({ term in
                    !term.isEmpty
                        && matchingTags.contains { tag in
                            let tag = tag.lowercased()
                            return (term.contains(":") ? tag : tag.minecraftPath).contains(term)
                        }
                })
            else { return nil }
            guard words.allSatisfy({ entry.primary.contains($0) || entry.information.contains($0) }), accepts(entries[entry.index]) else { return nil }
            let rank: Int
            if entry.names.contains(query) || entry.id == query {
                rank = 0
            } else if entry.names.contains(where: { $0.hasPrefix(query) }) || entry.path.hasPrefix(query) {
                rank = 1
            } else if entry.primary.contains(query) {
                rank = 2
            } else if words.allSatisfy({ entry.primary.contains($0) }) {
                rank = 3
            } else {
                rank = 4
            }
            return (entry.index, rank)
        }.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.prefix(limit).map { entries[$0.index] }
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "=", with: " ").split(whereSeparator: \.isWhitespace).joined(
            separator: " ")
    }

    package static func load(_ archive: ZipArchive, recipeArchives: [URL] = []) throws -> Self {
        let catalog = try BlockCatalog.shared.get()
        var issues: [String] = []
        func reference<Value>(_ name: String, read: () throws -> Value) throws -> Value? {
            do { return try read() } catch is CancellationError { throw CancellationError() } catch {
                issues.append("Unable to read resource reference \(name): " + error.localizedDescription)
                return nil
            }
        }
        var language: [String: String] = [:]
        let namespaces = Set(
            archive.entries.keys.compactMap { path -> String? in
                let parts = path.split(separator: "/")
                return parts.count > 2 && parts[0] == "assets" ? String(parts[1]) : nil
            })
        let blocks = Set(
            archive.entries.keys.compactMap { path -> String? in
                let parts = path.split(separator: "/")
                guard parts.count > 3, parts[0] == "assets", parts[2] == "blockstates", path.hasSuffix(".json") else { return nil }
                return parts[1] + ":" + parts.dropFirst(3).joined(separator: "/").dropLast(5)
            })
        _ = try reference("en_us.json") {
            try archive.readLayers(namespaces.sorted().map { "assets/\($0)/lang/en_us.json" }) { bytes in
                if let names = try reference("en_us.json", read: { try JSONDecoder().decode([String: String].self, from: bytes) }) {
                    language.merge(names) { _, new in new }
                }
            }
        }
        var names: [String: String] = [:]
        var kinds: [String: Set<String>] = [:]
        var namePriority: [String: Int] = [:]
        var aliases: [String: Set<String>] = [:]
        var kindNames: [String: [String: String]] = [:]
        for (key, name) in language {
            let parts = key.split(separator: ".")
            guard parts.count == 3, ["block", "item", "entity", "effect"].contains(String(parts[0])) else { continue }
            let id = String(parts[1]) + ":" + String(parts[2])
            let kind = String(parts[0])
            let priority = ["effect": 1, "entity": 2, "item": 3, "block": 4][kind]!
            if kind == "block", !blocks.contains(id) { continue }
            if kind == "item", archive.entries["assets/\(parts[1])/models/item/\(parts[2]).json"] == nil,
                archive.entries["assets/\(parts[1])/items/\(parts[2]).json"] == nil
            {
                continue
            }
            if kind == "effect", !namespaces.contains(String(parts[1])) { continue }
            if kind == "entity", let canonical = EntityIdentifier.translationAliases[id] {
                aliases[canonical, default: []].formUnion([id, name])
                continue
            }
            aliases[id, default: []].insert(name)
            kindNames[id, default: [:]][kind] = name
            kinds[id, default: []].insert(kind)
            if priority > (namePriority[id] ?? 0) {
                names[id] = name
                namePriority[id] = priority
            }
        }
        for id in blocks where catalog.blocks[id] != nil || kinds[id]?.contains("block") == true || !id.hasPrefix("minecraft:") {
            kinds[id, default: []].insert("block")
            let resource = ResourceIdentifier(id)
            let prefix = "assets/" + resource.namespace + "/"
            if archive.entries[prefix + "models/item/" + resource.path + ".json"] != nil || archive.entries[prefix + "items/" + resource.path + ".json"] != nil
            {
                kinds[id, default: []].insert("item")
            }
            if let name = language["block." + resource.namespace + "." + resource.path.replacingOccurrences(of: "/", with: ".")] {
                aliases[id, default: []].insert(name)
                names[id] = name
            } else if names[id] == nil {
                names[id] = resource.path.replacingOccurrences(of: "/", with: " ").split(separator: "_").map { $0.capitalized }.joined(separator: " ")
            }
        }
        var memberships: [String: [String: Set<String>]] = [:]
        var food: [String: [ResourceKnowledge.Fact]] = [:]
        for kind in ["block", "item", "entity_type"] {
            let resourceKind = kind == "entity_type" ? "entity" : kind
            let prefix = "data/minecraft/tags/" + kind + "/"
            let paths = archive.entries.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            var tags: [String: [String]] = [:]
            for path in paths {
                guard let data = try archive.read(path), let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let values = json["values"] as? [Any]
                else { continue }
                tags["minecraft:" + String(path.dropFirst(prefix.count).dropLast(5))] = values.compactMap { value in
                    value as? String ?? (value as? [String: Any])?["id"] as? String
                }
            }
            func members(_ tag: String, seen: Set<String>) -> Set<String> {
                guard !seen.contains(tag), seen.count < 32 else { return [] }
                var seen = seen
                seen.insert(tag)
                return (tags[tag] ?? []).reduce(into: Set<String>()) { result, value in
                    if value.hasPrefix("#") {
                        result.formUnion(members(String(value.dropFirst()), seen: seen))
                    } else {
                        result.insert(ResourceIdentifier(value).identifier)
                    }
                }
            }
            for tag in tags.keys {
                let values = members(tag, seen: [])
                for id in values { memberships[id, default: [:]][resourceKind, default: []].insert(tag) }
                if kind == "item", tag.hasSuffix("_food") {
                    let creature = String(tag.dropLast(5))
                    if kinds[creature]?.contains("entity") == true {
                        let ingredients = values.sorted().map { names[$0] ?? ResourceIdentifier($0).path.replacingOccurrences(of: "_", with: " ").capitalized }
                        let text = ingredients.prefix(8).joined(separator: ", ") + (ingredients.count > 8 ? " and \(ingredients.count-8) more" : "")
                        if !text.isEmpty { food[creature] = [.init(title: "Food", text: text)] }
                    }
                }
            }
        }
        let notes: [String: String] =
            try reference("ResourceNotes.json") {
                try AssetsResources.bundle.url(forResource: "ResourceNotes", withExtension: "json").map {
                    try JSONDecoder().decode([String: String].self, from: Data(contentsOf: $0))
                } ?? [:]
            } ?? [:]
        let articles: [String: ResourceKnowledge.Article] =
            try reference("ResourceArticles.json") {
                try AssetsResources.bundle.url(forResource: "ResourceArticles", withExtension: "json").map {
                    try JSONDecoder().decode([String: ResourceKnowledge.Article].self, from: Data(contentsOf: $0))
                } ?? [:]
            } ?? [:]
        let recipes =
            recipeArchives.isEmpty
            ? nil
            : ResourceRecipes(
                archives: recipeArchives,
                paths: archive.entries.keys.filter {
                    ($0.hasPrefix("data/minecraft/recipe/") || $0.hasPrefix("data/minecraft/recipes/")) && $0.hasSuffix(".json")
                })
        return Self(
            entries: kinds.map { id, types in
                let kindTags = (memberships[id] ?? [:]).mapValues { $0.sorted() }
                let tags = kindTags["block"] ?? kindTags["item"] ?? kindTags["entity"] ?? []
                return Entry(
                    id: id, name: names[id] ?? id, kinds: types, description: articles[id]?.summary ?? notes[id] ?? "", tags: [],
                    properties: catalog.blocks[id]?.properties ?? [:], groupDescription: categoryDescription(tags: tags),
                    stateCatalogVersion: catalog.blocks[id] == nil ? nil : catalog.version, facts: (articles[id]?.facts ?? []) + (food[id] ?? []),
                    source: articles[id]?.source,
                    aliases: (aliases[id] ?? []).subtracting([names[id] ?? id, id]).sorted(), kindNames: kindNames[id] ?? [:], kindTags: kindTags)
            }, recipes: recipes, issues: issues)
    }

    private static func categoryDescription(tags: [String]) -> String? {
        let families: [(String, String)] = [
            ("leaves", "Tree foliage with a cutout texture. Its saved distance and persistence states control leaf decay in Minecraft."),
            ("logs", "A tree trunk or stem. The axis state chooses the direction of its grain; it can be used for construction and crafting."),
            ("planks", "A wooden building material used in construction and crafting."),
            ("stairs", "A stepped building block. Facing, half and shape states describe its direction, height and corner connections."),
            ("slabs", "A half-height building block. The type state distinguishes bottom, top and double slabs."),
            ("doors", "A two-block entrance. Its states describe facing, hinge, upper or lower half, and whether it is open."),
            ("trapdoors", "A hinged hatch. Facing, half and open states describe its placement."),
            ("buttons", "A short-lived redstone input. Facing and attachment states describe the mounting surface."),
            ("pressure_plates", "A redstone input activated by objects standing on it."),
            ("rails", "A track for minecarts. Its shape state describes straight, sloped or curved track."),
            ("beds", "A two-part resting place. Its states distinguish the head and foot and their direction."),
            ("wool", "A colored building material. Wool can block the passage of vibrations to sculk sensors."),
            ("flowers", "A decorative plant. Saved block states describe any orientation or growth information available for it."),
            ("crops", "A cultivated plant. The age state records its current growth stage."),
            ("fences", "A narrow barrier whose connections depend on adjacent blocks."),
            ("walls", "A masonry barrier with saved connection and post states."),
            ("signs", "A text display. Its block data stores text, color and other sign settings."),
            ("swords", "A handheld weapon. Enchantments, damage and custom names belong to the individual item stack."),
            ("pickaxes", "A mining tool. Its individual item components store damage and enchantments."),
            ("axes", "A chopping tool. Its individual item components store damage and enchantments."),
            ("shovels", "A digging tool. Its individual item components store damage and enchantments."),
            ("hoes", "A farming tool. Its individual item components store damage and enchantments."),
            ("arrows", "A projectile for bows and crossbows. Special effects, when present, belong to the item stack."),
            ("fishes", "An aquatic creature."),
            ("boats", "A rideable water vehicle."),
        ]
        for (tag, description) in families where tags.contains("minecraft:" + tag) { return description }
        return nil
    }
}
