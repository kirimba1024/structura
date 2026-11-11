import Foundation

package struct ResourceCatalogIndex: Sendable {
    package struct Results: Sendable {
        package let search: String
        package let entries: [ResourceGuide.Entry]
        package let kind: String?
    }

    private let guide: ResourceGuide
    private let kind: String?
    private let available: Set<String>
    private let ordered: [ResourceGuide.Entry]

    package init(guide: ResourceGuide, kind: String?, catalog: CreativeCatalog?, accepts: @Sendable (ResourceGuide.Entry) -> Bool = { _ in true }) {
        self.guide = guide
        self.kind = kind
        let entries = guide.entries.filter { (kind == nil || $0.kinds.contains(kind!)) && accepts($0) }
        available = Set(entries.map(\.id))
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

    package func search(_ search: String) -> Results {
        let entries: [ResourceGuide.Entry]
        if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            entries = ordered
        } else {
            entries = guide.search(search, kind: kind, limit: guide.entries.count).filter {
                available.contains($0.id)
            }
        }
        return Results(search: search, entries: entries, kind: kind)
    }
}
