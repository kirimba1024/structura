import Formats
import Foundation
import Minecraft
import WorldModel

package struct CreativeCatalog: Decodable, Sendable {
    package struct Tab: Decodable, Sendable, Identifiable {
        package let id: String
        package let name: String
        package let icon: String
        package let entries: [String]
        package init(id: String, name: String, icon: String, entries: [String]) {
            self.id = id
            self.name = name
            self.icon = icon
            self.entries = entries
        }
    }
    package let version: String
    package let clientSHA256: String?
    package let tabs: [Tab]
    package let search: [String]
    package let itemTints: [String: [UInt32]]
    package let blockItems: [String: String]?

    package init(
        version: String, clientSHA256: String? = nil, tabs: [Tab], search: [String], itemTints: [String: [UInt32]] = [:], blockItems: [String: String]? = nil
    ) {
        self.version = version
        self.clientSHA256 = clientSHA256
        self.tabs = tabs
        self.search = search
        self.itemTints = itemTints
        self.blockItems = blockItems
    }

    private static let profiles = Result<[Self], Error> {
        guard let url = AssetsResources.bundle.url(forResource: "CreativeCatalogs", withExtension: "json") else {
            throw WorldError.invalid("Creative catalog data is missing")
        }
        return try JSONDecoder().decode([Self].self, from: Data(contentsOf: url))
    }
    package static func bundled(version: String) throws -> Self? {
        try profiles.get().first { $0.version == version }
    }

    package static func load(_ archive: ZipArchive, version: String) throws -> Self? {
        if let data = try archive.read("structura/creative_catalog.json", limit: 4 << 20) {
            let value = try JSONDecoder().decode(Self.self, from: data)
            guard value.version == version else { throw WorldError.invalid("Creative catalog does not match Minecraft \(version)") }
            try value.validate()
            return value
        }
        let value = try bundled(version: version)
        try value?.validate()
        return value
    }

    package func validate() throws {
        guard tabs.count <= 256, Set(tabs.map(\.id)).count == tabs.count, search.count <= 65_536, Set(search).count == search.count,
            tabs.reduce(0, { $0 + $1.entries.count }) <= 262_144, itemTints.count <= 65_536
        else {
            throw WorldError.invalid("Creative catalog exceeds its limits or repeats a tab")
        }
        func valid(_ id: String) -> Bool {
            id.contains(":") && !id.hasPrefix(":") && !id.hasSuffix(":") && !id.contains("..") && !id.contains(" ") && id.utf8.count <= 256
        }
        guard search.allSatisfy(valid),
            tabs.allSatisfy({
                valid($0.id) && valid($0.icon) && !$0.name.isEmpty && $0.name.utf8.count <= 256 && Set($0.entries).count == $0.entries.count
                    && $0.entries.allSatisfy(valid)
            }),
            itemTints.allSatisfy({ valid($0.key) && $0.value.count <= 8 }),
            (blockItems?.count ?? 0) <= 65_536, blockItems?.allSatisfy({ valid($0.key) && valid($0.value) }) ?? true
        else {
            throw WorldError.invalid("Creative catalog contains invalid resource identifiers or entries")
        }
    }

    package static func resourceTabs(entries: [ResourceGuide.Entry], catalog: Self?, kind: String? = nil) -> [Tab] {
        let entries = entries.filter { kind == nil || $0.kinds.contains(kind!) }
        let available = Set(
            entries.filter { entry in
                (kind == nil || kind == "block" || kind == "item") && !entry.kinds.isDisjoint(with: ["block", "item"])
            }.map(\.id))
        let creative = kind == nil || kind == "block" || kind == "item"
        let variants = entries.reduce(into: [String: [ResourceGuide.Entry]]()) { result, entry in
            guard kind == "block", let item = catalog?.blockItems?[entry.id], item != entry.id else { return }
            result[item, default: []].append(entry)
        }.mapValues { values in
            values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.map(\.id)
        }
        var result = (creative ? catalog?.tabs ?? [] : []).map { tab -> Tab in
            var seen = Set<String>()
            let members = tab.entries.flatMap { id in
                (available.contains(id) ? [id] : []) + (variants[id] ?? [])
            }.filter { seen.insert($0).inserted }
            return Tab(id: tab.id, name: tab.name, icon: tab.icon, entries: members)
        }
        let known = Set(result.flatMap(\.entries))
        let entities = kind == nil || kind == "entity" ? entries.filter { $0.kinds.contains("entity") } : []
        let effects = kind == nil || kind == "effect" ? entries.filter { $0.kinds.contains("effect") }.map(\.id) : []
        let other = entries.filter {
            creative && !known.contains($0.id) && !$0.kinds.isDisjoint(with: ["block", "item"])
        }.map(\.id)
        for group in EntityCatalogGroup.allCases where group != .all {
            let members = entities.filter { group.matches($0.id) }.map(\.id)
            guard !members.isEmpty else { continue }
            let name = CreativeResourceGroup(rawValue: group.rawValue)
            result.append(Tab(id: "structura:entities/" + group.identifier, name: group.rawValue, icon: name?.icon ?? "minecraft:barrier", entries: members))
        }
        for (id, name, icon, members) in [
            ("structura:effects", "Status effects", "minecraft:strength", effects),
            ("structura:other", "Other resources", "minecraft:chest", other),
        ] where !members.isEmpty {
            result.append(Tab(id: id, name: name, icon: icon, entries: members))
        }
        return result
    }
}
