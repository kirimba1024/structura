import Minecraft
import Formats
import Foundation

package struct ResourceGuide: Sendable {
    package struct Entry: Identifiable, Sendable {
        package let id: String
        package let name: String
        package let kinds: Set<String>
        package let description: String
        package let tags: [String]
        package let properties: [String: [String]]
        package let groupDescription: String?
        package let stateCatalogVersion: String?
        package let facts: [ResourceKnowledge.Fact]
        package let source: URL?

        package init(id: String,name: String,kinds: Set<String>,description: String,tags: [String],properties: [String:[String]],groupDescription: String? = nil,stateCatalogVersion: String? = nil,facts: [ResourceKnowledge.Fact] = [],source: URL? = nil) {
            self.id = id; self.name = name; self.kinds = kinds; self.description = description
            self.tags = tags; self.properties = properties; self.groupDescription = groupDescription
            self.facts = facts+ResourceKnowledge.facts(tags: tags,properties: properties); self.source = source
            self.stateCatalogVersion = stateCatalogVersion
        }

        package var summary: String {
            description.isEmpty ? groupDescription ?? ResourceKnowledge.summary(name: name,kinds: kinds,properties: properties) : description
        }

        package var wiki: URL? {
            guard ResourceIdentifier(id).namespace == "minecraft" else { return nil }
            let title = name.replacingOccurrences(of: " ",with: "_")
            return URL(string: "https://minecraft.wiki/w/"+title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)
        }
    }
    package let entries: [Entry]
    package let recipes: ResourceRecipes?
    private let indices: [String: Int]
    private struct SearchEntry: Sendable {
        let index: Int
        let name: String
        let id: String
        let path: String
        let primary: String
        let information: String
    }
    private let searchEntries: [SearchEntry]
    private static let commonBlocks = Dictionary(uniqueKeysWithValues: ["stone","dirt","grass_block","cobblestone","oak_planks"].enumerated().map { ("minecraft:"+$0.element,$0.offset) })
    package static let catalog: Result<Self,Error> = Result {
        let catalog = try BlockCatalog.shared.get()
        return Self(entries: catalog.blocks.map { id,block in
            Entry(id: id,name: id.minecraftPath.split(separator: "_").map { $0.capitalized }.joined(separator: " "),
                  kinds: ["block"],description: "",tags: [],properties: block.properties,stateCatalogVersion: catalog.version)
        })
    }

    package init(entries: [Entry],recipes: ResourceRecipes? = nil) {
        self.recipes = recipes
        self.entries = entries.sorted {
            (Self.commonBlocks[$0.id] ?? Int.max,$0.name,$0.id) < (Self.commonBlocks[$1.id] ?? Int.max,$1.name,$1.id)
        }
        indices = Dictionary(uniqueKeysWithValues: self.entries.enumerated().map { ($0.element.id,$0.offset) })
        searchEntries = self.entries.enumerated().map { index,entry in
            let name = Self.normalized(entry.name),id = Self.normalized(entry.id)
            return SearchEntry(index: index,name: name,id: id,path: Self.normalized(entry.id.minecraftPath),
                primary: name+" "+id,information: Self.normalized(([entry.summary,entry.groupDescription ?? ""]+entry.facts.map { $0.title+" "+$0.text }+entry.tags+entry.properties.keys.sorted().map {
                    $0+" "+entry.properties[$0]!.joined(separator: " ")
                }).joined(separator: " ")))
        }
    }

    package func entry(_ identifier: String) -> Entry? { indices[ResourceIdentifier(identifier).identifier].map { entries[$0] } }

    package func search(_ query: String,kind: String? = nil,limit: Int = 8) -> [Entry] {
        guard limit > 0 else { return [] }
        let query = Self.normalized(query),words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return searchEntries.compactMap { entry -> (Int,Int)? in
            if let kind,!entries[entry.index].kinds.contains(kind) { return nil }
            guard words.allSatisfy({ entry.primary.contains($0) || entry.information.contains($0) }) else { return nil }
            let rank = entry.name == query || entry.id == query ? 0 : entry.name.hasPrefix(query) || entry.path.hasPrefix(query) ? 1 : entry.primary.contains(query) ? 2 : words.allSatisfy({ entry.primary.contains($0) }) ? 3 : 4
            return (entry.index,rank)
        }.sorted { ($0.1,$0.0) < ($1.1,$1.0) }.prefix(limit).map { entries[$0.0] }
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "_",with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    package static func load(_ archive: ZipArchive,recipeArchives: [URL] = []) throws -> Self {
        let catalog = try BlockCatalog.shared.get()
        let language = try archive.read("assets/minecraft/lang/en_us.json").map {
            try JSONDecoder().decode([String: String].self,from: $0)
        } ?? [:]
        var names: [String: String] = [:],kinds: [String: Set<String>] = [:],namePriority: [String: Int] = [:]
        for (key,name) in language {
            let parts = key.split(separator: ".")
            guard parts.count == 3,["block","item","entity"].contains(String(parts[0])) else { continue }
            let id = String(parts[1])+":"+String(parts[2])
            let kind = String(parts[0]),priority = ["entity":1,"item":2,"block":3][kind]!
            if kind == "item",archive.entries["assets/\(parts[1])/models/item/\(parts[2]).json"] == nil,
               archive.entries["assets/\(parts[1])/items/\(parts[2]).json"] == nil { continue }
            if kind == "entity",EntityIdentifier.translationAliases[id] != nil { continue }
            kinds[id,default: []].insert(kind)
            if priority > (namePriority[id] ?? 0) { names[id] = name; namePriority[id] = priority }
        }
        for id in catalog.blocks.keys {
            kinds[id,default: []].insert("block")
            if archive.entries["assets/minecraft/models/item/"+id.minecraftPath+".json"] != nil {
                kinds[id,default: []].insert("item")
            }
            if names[id] == nil { names[id] = id.minecraftPath.split(separator: "_").map { $0.capitalized }.joined(separator: " ") }
        }
        var memberships: [String: Set<String>] = [:]
        var food: [String:[ResourceKnowledge.Fact]] = [:]
        for kind in ["block","item","entity_type"] {
            let prefix = "data/minecraft/tags/"+kind+"/"
            let paths = archive.entries.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            var tags: [String: [String]] = [:]
            for path in paths {
                guard let data = try archive.read(path),let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],let values = json["values"] as? [Any] else { continue }
                tags["minecraft:"+String(path.dropFirst(prefix.count).dropLast(5))] = values.compactMap { value in
                    value as? String ?? (value as? [String: Any])?["id"] as? String
                }
            }
            func members(_ tag: String,seen: Set<String>) -> Set<String> {
                guard !seen.contains(tag),seen.count < 32 else { return [] }
                var seen = seen; seen.insert(tag)
                return (tags[tag] ?? []).reduce(into: Set<String>()) { result,value in
                    if value.hasPrefix("#") { result.formUnion(members(String(value.dropFirst()),seen: seen)) }
                    else { result.insert(ResourceIdentifier(value).identifier) }
                }
            }
            for tag in tags.keys {
                let values = members(tag,seen: [])
                for id in values { memberships[id,default: []].insert(tag) }
                if kind == "item",tag.hasSuffix("_food") {
                    let creature = String(tag.dropLast(5))
                    if kinds[creature]?.contains("entity") == true {
                        let ingredients = values.sorted().map { names[$0] ?? ResourceIdentifier($0).path.replacingOccurrences(of: "_",with: " ").capitalized }
                        let text = ingredients.prefix(8).joined(separator: ", ")+(ingredients.count > 8 ? " and \(ingredients.count-8) more" : "")
                        if !text.isEmpty { food[creature] = [.init(title: "Food",text: text+". From this Minecraft version's food tag.")] }
                    }
                }
            }
        }
        let notes = try AssetsResources.bundle.url(forResource: "ResourceNotes",withExtension: "json").map {
            try JSONDecoder().decode([String: String].self,from: Data(contentsOf: $0))
        } ?? [:]
        let articles = try AssetsResources.bundle.url(forResource: "ResourceArticles",withExtension: "json").map {
            try JSONDecoder().decode([String:ResourceKnowledge.Article].self,from: Data(contentsOf: $0))
        } ?? [:]
        let recipes = recipeArchives.isEmpty ? nil : ResourceRecipes(archives: recipeArchives,paths: archive.entries.keys.filter {
            ($0.hasPrefix("data/minecraft/recipe/") || $0.hasPrefix("data/minecraft/recipes/")) && $0.hasSuffix(".json")
        })
        return Self(entries: kinds.map { id,types in
            let tags = (memberships[id] ?? []).sorted()
            return Entry(id: id,name: names[id] ?? id,kinds: types,description: articles[id]?.summary ?? notes[id] ?? "",tags: tags,
                         properties: catalog.blocks[id]?.properties ?? [:],groupDescription: categoryDescription(tags: tags),
                         stateCatalogVersion: catalog.blocks[id] == nil ? nil : catalog.version,facts: (articles[id]?.facts ?? [])+(food[id] ?? []),source: articles[id]?.source)
        },recipes: recipes)
    }

    private static func categoryDescription(tags: [String]) -> String? {
        let families: [(String,String)] = [
            ("leaves","Tree foliage with a cutout texture. Its saved distance and persistence states control leaf decay in Minecraft."),
            ("logs","A tree trunk or stem. The axis state chooses the direction of its grain; it can be used for construction and crafting."),
            ("planks","A wooden building material used in construction and crafting."),
            ("stairs","A stepped building block. Facing, half and shape states describe its direction, height and corner connections."),
            ("slabs","A half-height building block. The type state distinguishes bottom, top and double slabs."),
            ("doors","A two-block entrance. Its states describe facing, hinge, upper or lower half, and whether it is open."),
            ("trapdoors","A hinged hatch. Facing, half and open states describe its placement."),
            ("buttons","A short-lived redstone input. Facing and attachment states describe the mounting surface."),
            ("pressure_plates","A redstone input activated by objects standing on it."),
            ("rails","A track for minecarts. Its shape state describes straight, sloped or curved track."),
            ("beds","A two-part resting place. Its states distinguish the head and foot and their direction."),
            ("wool","A colored building material. Wool can block the passage of vibrations to sculk sensors."),
            ("flowers","A decorative plant. Saved block states describe any orientation or growth information available for it."),
            ("crops","A cultivated plant. The age state records its current growth stage."),
            ("fences","A narrow barrier whose connections depend on adjacent blocks."),
            ("walls","A masonry barrier with saved connection and post states."),
            ("signs","A text display. Its block data stores text, color and other sign settings."),
            ("swords","A handheld weapon. Enchantments, damage and custom names belong to the individual item stack."),
            ("pickaxes","A mining tool. Its individual item components store damage and enchantments."),
            ("axes","A chopping tool. Its individual item components store damage and enchantments."),
            ("shovels","A digging tool. Its individual item components store damage and enchantments."),
            ("hoes","A farming tool. Its individual item components store damage and enchantments."),
            ("arrows","A projectile for bows and crossbows. Special effects, when present, belong to the item stack."),
            ("fishes","An aquatic creature. Its saved entity data describes the individual fish and any variant."),
            ("boats","A rideable water vehicle. Passengers and other instance data are stored with the entity.")
        ]
        for (tag,description) in families where tags.contains("minecraft:"+tag) { return description }
        return nil
    }
}
