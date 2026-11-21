import CryptoKit
import Foundation
import Synchronization
import WorldModel

package final class WikiLibrary: Sendable {
    package static let referenceVersion = "1.21.1"
    package struct File: Codable, Sendable {
        package let bytes: Int
        package let sha256: String
    }
    package struct Index: Codable, Sendable {
        package let schemaVersion: Int
        package let clientVersion: String
        package let clientSHA256: String
        package let files: [String: File]
        package let articles: [String: String]
        package var ingredientTags: [String: [String]]? = nil
    }
    package struct Page: Sendable {
        package let article: WikiSchema.Article
        package let resource: WikiSchema.Resource?
        package let name: String
        package let summary: String?
        package let overview: String?
        package let preview: WikiSchema.Preview
        package let facts: [WikiSchema.Fact]
        package let recipes: [WikiSchema.Recipe]
        package let obtaining: [WikiSchema.Obtaining]
        package let related: [WikiSchema.Related]
    }
    private struct Cache {
        var files: [String: [String: WikiSchema.Article]] = [:]
        var order: [String] = []
    }
    package let manifest: WikiManifest
    package let index: Index
    private let read: @Sendable (String) throws -> Data
    private let cache = Mutex(Cache())
    private static let reference: Result<WikiLibrary, Error> = Result {
        guard let url = AssetsResources.bundle.url(forResource: "manifest", withExtension: "json", subdirectory: "Wiki"),
            let manifest = try WikiManifest.bundled(clientVersion: referenceVersion)
        else { throw WorldError.invalid("Prepared Wiki inventory is missing") }
        let root = url.deletingLastPathComponent()
        let data = try bytes(root.appendingPathComponent("catalog.json"))
        return try WikiLibrary(index: JSONDecoder().decode(Index.self, from: data), manifest: manifest) { name in
            try bytes(root.appendingPathComponent(name))
        }
    }
    package static let referenceGuide: Result<ResourceGuide, Error> = Result {
        let manifest = try reference.get().manifest
        let groups = Dictionary(grouping: manifest.records, by: \.resourceID)
        let entries = groups.map { id, records in
            let primary = records.first { $0.kinds.contains(.block) } ?? records.first { $0.kinds.contains(.item) } ?? records[0]
            let names = Dictionary(uniqueKeysWithValues: records.flatMap { record in record.kinds.map { ($0.rawValue, record.name) } })
            return ResourceGuide.Entry(
                id: id, name: primary.name, kinds: Set(names.keys), description: "", tags: [], properties: [:],
                aliases: Array(Set(records.flatMap { $0.aliases + $0.bookTitles })).sorted(), kindNames: names)
        }
        return ResourceGuide(entries: entries, coverage: .bundledWiki)
    }

    package static func bundled(clientVersion: String) throws -> WikiLibrary? {
        guard clientVersion == referenceVersion else { return nil }
        return try reference.get()
    }

    package init(index: Index, manifest: WikiManifest, read: @escaping @Sendable (String) throws -> Data) throws {
        try WikiSchema.require(
            index.schemaVersion == 1 && index.clientVersion == manifest.header.clientVersion
                && index.clientSHA256 == manifest.header.clientSHA256, "Prepared Wiki content belongs to another client")
        let ids = manifest.articleIDs
        try WikiSchema.require(
            index.files.count <= 256 && index.articles.count <= 8192 && Set(index.articles.keys).isSubset(of: ids)
                && Set(index.articles.values) == Set(index.files.keys), "Prepared Wiki index has missing or unknown articles")
        var total = 0
        for (name, file) in index.files {
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            try WikiSchema.require(
                parts.count == 2 && parts[0] == "articles" && parts[1].hasSuffix(".json")
                    && parts[1].utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0) }
                    && !name.contains("..") && (1...(512 << 10)).contains(file.bytes)
                    && file.sha256.utf8.count == 64 && file.sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) },
                "Prepared Wiki file has invalid provenance or limits")
            total += file.bytes
        }
        try WikiSchema.require(total <= 16 << 20, "Prepared Wiki content exceeds its bundle budget")
        let tags = index.ingredientTags ?? [:]
        try WikiSchema.require(tags.count <= 4096 && tags.values.reduce(0) { $0 + $1.count } <= 65_536, "Prepared Wiki ingredient groups exceed their budget")
        for (tag, items) in tags {
            try WikiSchema.require(
                WikiSchema.identifier(tag) && !items.isEmpty && Set(items).count == items.count
                    && items.allSatisfy { manifest.record(.init(resourceID: $0, kind: .item)) != nil }, "Prepared Wiki ingredient group contains unknown items")
        }
        self.index = index
        self.manifest = manifest
        self.read = read
    }

    package func page(resource: WikiSchema.Resource, check: @Sendable () throws -> Void = {}) throws -> Page? {
        guard let record = manifest.record(resource), let article = try article(record.articleID, check: check),
            article.identity.resources.contains(resource)
        else { return nil }
        let variant = article.variantFacts.first { $0.resource == resource }
        let refs = variant?.recipeRefs ?? record.recipeRefs
        let recipes = article.identity.familyID == nil ? article.recipes : refs.compactMap { ref in article.recipes.first { $0.recipeRef == ref } }
        return Page(
            article: article, resource: resource, name: record.name,
            summary: variant?.summary ?? (article.identity.familyID == nil ? article.summary : nil),
            overview: article.identity.familyID == nil ? nil : article.summary,
            preview: variant?.preview ?? .init(presentation: article.preview.presentation, resource: resource, blocker: article.preview.blocker),
            facts: article.facts(for: resource), recipes: recipes, obtaining: variant?.obtaining ?? article.obtaining,
            related: related(for: resource, links: variant?.related ?? article.related))
    }

    package func page(articleID: String, check: @Sendable () throws -> Void = {}) throws -> Page? {
        guard let article = try article(articleID, check: check) else { return nil }
        let variant = article.preview.resource.flatMap { resource in article.variantFacts.first { $0.resource == resource } }
        let references = variant?.recipeRefs ?? article.preview.resource.flatMap { manifest.record($0)?.recipeRefs }
        let recipes =
            article.identity.familyID == nil
            ? article.recipes : references.map { refs in refs.compactMap { ref in article.recipes.first { $0.recipeRef == ref } } } ?? article.recipes
        return Page(
            article: article, resource: nil, name: article.identity.name, summary: article.summary, overview: nil, preview: article.preview,
            facts: article.preview.resource.map { article.facts(for: $0) } ?? article.keyFacts, recipes: recipes,
            obtaining: variant?.obtaining ?? article.obtaining, related: related(for: nil, links: variant?.related ?? article.related))
    }

    package func article(_ identifier: String, check: @Sendable () throws -> Void = {}) throws -> WikiSchema.Article? {
        guard let file = index.articles[identifier] else { return nil }
        return try load(file, check: check)[identifier]
    }

    package func validate(check: @Sendable () throws -> Void = {}) throws {
        for file in index.files.keys.sorted() { _ = try load(file, check: check) }
    }

    private func related(for resource: WikiSchema.Resource?, links: [WikiSchema.Related]) -> [WikiSchema.Related] {
        var links = links.filter { $0.reason != "Explore a related resource." && (resource == nil || $0.resource != resource) }
        if let resource, resource.kind == .entity {
            let egg = WikiSchema.Resource(resourceID: resource.resourceID + "_spawn_egg", kind: .item)
            if let record = manifest.record(egg), !links.contains(where: { $0.resource == egg }) {
                links.insert(.init(articleID: record.articleID, reason: "The spawn egg for this creature.", resource: egg), at: 0)
            }
        }
        return Array(links.prefix(8))
    }

    package func ingredients(_ slot: WikiSchema.Recipe.Slot) -> [String] {
        var seen = Set<String>()
        return slot.alternatives.flatMap { value in value.kind == .item ? [value.resourceID] : index.ingredientTags?[value.resourceID] ?? [] }
            .filter { seen.insert($0).inserted }
    }

    package func title(for articleID: String) -> String? {
        manifest.header.topics.first { $0.articleID == articleID }?.title
            ?? manifest.records.first { $0.articleID == articleID }?.name
    }

    private static func bytes(_ url: URL) throws -> Data {
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        let data = try stream.read(upToCount: (512 << 10) + 1) ?? Data()
        try WikiSchema.require(data.count <= 512 << 10, "Prepared Wiki file exceeds its read budget")
        return data
    }

    private func load(_ name: String, check: @Sendable () throws -> Void) throws -> [String: WikiSchema.Article] {
        try check()
        if let ready = cache.withLock({ value -> [String: WikiSchema.Article]? in
            guard let ready = value.files[name] else { return nil }
            value.order.removeAll { $0 == name }
            value.order.append(name)
            return ready
        }) {
            return ready
        }
        guard let file = index.files[name] else { throw WorldError.invalid("Prepared Wiki file is not indexed") }
        let data = try read(name)
        try check()
        try WikiSchema.require(
            data.count == file.bytes && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == file.sha256,
            "Prepared Wiki content differs from its checked bundle")
        let articles = try JSONDecoder().decode([WikiSchema.Article].self, from: data)
        try WikiSchema.require(!articles.isEmpty && articles.count <= 64, "Prepared Wiki batch exceeds its article limit")
        var values: [String: WikiSchema.Article] = [:]
        for article in articles {
            try check()
            try article.validate(in: manifest)
            try WikiSchema.require(article.recipes.allSatisfy { $0.origin == .client }, "Prepared Wiki recipes must describe their versioned client reference")
            try WikiSchema.require(
                article.recipes.flatMap(\.slots).flatMap(\.alternatives).allSatisfy {
                    $0.kind == .item || index.ingredientTags?[$0.resourceID] != nil
                }, "Prepared Wiki recipe has no checked ingredient group")
            let id = article.identity.articleID
            try WikiSchema.require(index.articles[id] == name && values[id] == nil, "Prepared Wiki article has a conflicting route")
            try WikiSchema.require(
                [.drafted, .editorialReviewed, .visualReviewed, .accepted].contains(article.provenance.editorialState),
                "Prepared Wiki article has no readable editorial draft")
            values[id] = article
        }
        try WikiSchema.require(Set(values.keys) == Set(index.articles.filter { $0.value == name }.keys), "Prepared Wiki batch omits indexed articles")
        cache.withLock {
            $0.files[name] = values
            $0.order.removeAll { $0 == name }
            $0.order.append(name)
            while $0.order.count > 2 { $0.files[$0.order.removeFirst()] = nil }
        }
        return values
    }
}
