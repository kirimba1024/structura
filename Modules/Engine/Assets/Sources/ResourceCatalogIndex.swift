import Foundation

package struct ResourceCatalogIndex: Sendable {
    package struct Results: Sendable {
        package let search: String
        package let category: String?
        package let entries: [ResourceGuide.Entry]
        package let kind: String?
    }

    package let tabs: [CreativeCatalog.Tab]
    package let missingModTabs: Bool
    private let guide: ResourceGuide
    private let kind: String?
    private let available: Set<String>
    private let ordered: [ResourceGuide.Entry]
    private let memberships: [String: Set<String>]
    private let creativeTabs: Set<String>

    package init(guide: ResourceGuide, kind: String?, catalog: CreativeCatalog?, accepts: @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }) {
        self.guide = guide
        self.kind = kind
        let entries = guide.entries.filter { (kind == nil || $0.kinds.contains(kind!)) && accepts($0) }
        available = Set(entries.map(\.id))
        tabs = CreativeCatalog.resourceTabs(entries: entries, catalog: catalog, kind: kind)
        memberships = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, Set($0.entries)) })
        creativeTabs = Set((catalog?.tabs ?? []).map(\.id))
        let known = Set((catalog?.tabs ?? []).flatMap(\.entries))
        missingModTabs = entries.contains {
            !$0.id.hasPrefix("minecraft:") && !$0.kinds.isDisjoint(with: ["item", "block"])
                && !known.contains($0.id) && !(kind == "block" && catalog?.blockItems?[$0.id].map(known.contains) == true)
        }
        let creative = kind == nil || kind == "block" || kind == "item"
        let ranks = Dictionary(uniqueKeysWithValues: (creative ? catalog?.search ?? [] : []).enumerated().map { ($0.element, $0.offset) })
        ordered = entries.sorted {
            func rank(_ entry: ResourceGuide.Entry) -> (Int, Int, String, String) {
                let item = kind == "block" ? catalog?.blockItems?[entry.id] ?? entry.id : entry.id
                return (ranks[item] ?? Int.max, item == entry.id ? 0 : 1, entry.name, entry.id)
            }
            return rank($0) < rank($1)
        }
    }

    package func search(_ search: String, category: String?) -> Results {
        let selected = category.flatMap { id in tabs.first { $0.id == id || $0.name == id } }
        let membership = selected.flatMap { memberships[$0.id] }
        let entries: [ResourceGuide.Entry]
        if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entries = category == nil ? ordered : (selected?.entries ?? []).compactMap { guide.entry($0) }
        } else {
            entries = guide.search(search, kind: kind, limit: guide.entries.count).filter {
                available.contains($0.id) && (category == nil || membership?.contains($0.id) == true)
            }
        }
        let selectedKind =
            kind
            ?? (selected?.id == "structura:effects"
                ? "effect"
                : selected?.id.hasPrefix("structura:entities/") == true
                    ? "entity"
                    : selected.map { creativeTabs.contains($0.id) } == true ? "item" : nil)
        return Results(search: search, category: category, entries: entries, kind: selectedKind)
    }
}
