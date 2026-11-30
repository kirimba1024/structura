import CryptoKit
import Foundation
import WorldModel

package struct WikiManifest: Sendable {
    package struct Record: Codable, Sendable {
        package let resourceID: String
        package let kinds: [WikiSchema.Kind]
        package let name: String
        package let articleID: String
        package let familyID: String?
        package let variantID: String
        package let bookTitles: [String]
        package let aliases: [String]
        package let recipeRefs: [String]
        package let relatedIDs: [String]
        package let review: WikiSchema.Review

        package var bookResource: WikiSchema.Resource {
            WikiSchema.Resource(resourceID: resourceID, kind: kinds.contains(.block) ? .block : kinds[0])
        }
    }
    package struct Topic: Codable, Sendable {
        package let articleID: String
        package let familyID: String?
        package let title: String
        package let review: WikiSchema.Review
    }
    package struct Recipe: Codable, Sendable {
        package let recipeRef: String
        package let type: String
        package let resultID: String?
        package let count: Int?
        package let blocker: String?
    }
    package struct Header: Codable, Sendable {
        package let schemaVersion: Int
        package let edition: String
        package let clientVersion: String
        package let clientSHA256: String
        package let registrySHA256: String
        package let entityAliasesSHA256: String
        package let resourceFiles: [String]
        package let recipeFile: String
        package let topics: [Topic]
        package let files: [String: String]
    }
    package let header: Header
    package let records: [Record]
    package let recipes: [Recipe]
    package let articleIDs: Set<String>
    private let indices: [WikiSchema.Resource: Int]
    private let recipeIndices: [String: Int]

    package var uniqueResourceCount: Int { Set(records.map(\.resourceID)).count }
    package var plannedArticleCount: Int { articleIDs.count }
    package var registryCounts: [WikiSchema.Kind: Int] {
        Dictionary(uniqueKeysWithValues: WikiSchema.Kind.allCases.map { kind in (kind, records.filter { $0.kinds.contains(kind) }.count) })
    }

    package func record(_ resource: WikiSchema.Resource) -> Record? { indices[resource].map { records[$0] } }
    package func recipe(_ identifier: String) -> Recipe? { recipeIndices[identifier].map { recipes[$0] } }

    package func bookTargets(_ title: String, kind: WikiSchema.Kind? = nil) -> [Record] {
        let title = title.replacingOccurrences(of: "_", with: " ").lowercased()
        return records.filter { record in
            (kind == nil || record.kinds.contains(kind!))
                && (record.bookTitles + record.aliases).contains {
                    $0.replacingOccurrences(of: "_", with: " ").lowercased() == title
                }
        }
    }

    package static func bundled(clientVersion: String) throws -> Self? {
        guard let url = AssetsResources.bundle.url(forResource: "manifest", withExtension: "json", subdirectory: "Wiki") else {
            throw WorldError.invalid("Wiki manifest is missing")
        }
        let data = try Data(contentsOf: url)
        let header = try JSONDecoder().decode(Header.self, from: data)
        guard header.clientVersion == clientVersion else { return nil }
        return try Self(header: header) { filename in try Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent(filename)) }
    }

    package init(header: Header, read: (String) throws -> Data) throws {
        try WikiSchema.require(
            header.schemaVersion == 1 && header.edition == "java" && WikiSchema.text(header.clientVersion), "Unsupported Wiki schema or edition")
        let names = header.resourceFiles + [header.recipeFile]
        try WikiSchema.require(
            !header.resourceFiles.isEmpty && names.count <= 16 && Set(names).count == names.count && Set(names) == Set(header.files.keys)
                && names.allSatisfy { $0.hasSuffix(".json") && !$0.contains("/") && !$0.contains("..") },
            "Wiki manifest has invalid resource files")
        func hash(_ value: String) -> Bool { value.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
        try WikiSchema.require(
            [header.clientSHA256, header.registrySHA256, header.entityAliasesSHA256].allSatisfy(hash) && header.files.values.allSatisfy(hash),
            "Wiki manifest has invalid source hashes")
        func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
            let bytes = try read(name)
            try WikiSchema.require(
                bytes.count <= 512 << 10 && SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == header.files[name],
                "Wiki resource exceeds its budget or differs from its manifest: " + name)
            return try JSONDecoder().decode(type, from: bytes)
        }
        let records = try header.resourceFiles.flatMap { try decode([Record].self, $0) }
        let recipes = try decode([Recipe].self, header.recipeFile)
        try WikiSchema.require(records.count <= 8192 && recipes.count <= 16384 && header.topics.count <= 256, "Wiki inventory exceeds its limits")
        let articleIDs = Set(records.map(\.articleID) + header.topics.map(\.articleID))
        let families = Dictionary(grouping: header.topics.compactMap { topic in topic.familyID.map { ($0, topic.articleID) } }, by: { $0.0 })
        try WikiSchema.require(families.values.allSatisfy { $0.count == 1 }, "Wiki family has conflicting articles")
        let recipeIDs = Set(recipes.map(\.recipeRef))
        var indices: [WikiSchema.Resource: Int] = [:]
        var aliases: [String: String] = [:]
        for (index, record) in records.enumerated() {
            try WikiSchema.require(
                [record.resourceID, record.articleID, record.variantID].allSatisfy(WikiSchema.identifier) && record.variantID == record.resourceID
                    && (record.familyID.map(WikiSchema.identifier) ?? true),
                "Wiki record contains an invalid identity")
            try WikiSchema.require(
                !record.kinds.isEmpty && Set(record.kinds).count == record.kinds.count && (record.kinds.count == 1 || Set(record.kinds) == [.block, .item]),
                "Wiki record merges unrelated registry kinds")
            if let family = record.familyID {
                try WikiSchema.require(families[family]?.first?.1 == record.articleID, "Wiki record has a dangling family")
            }
            try WikiSchema.require(
                WikiSchema.text(record.name, limit: 256) && !record.bookTitles.isEmpty && record.bookTitles.count <= 32 && record.aliases.count <= 32
                    && (record.bookTitles + record.aliases).allSatisfy { WikiSchema.text($0, limit: 256) },
                "Wiki record has invalid names or book aliases")
            try WikiSchema.require(
                Set(record.recipeRefs).count == record.recipeRefs.count && Set(record.recipeRefs).isSubset(of: recipeIDs)
                    && Set(record.relatedIDs).count == record.relatedIDs.count && Set(record.relatedIDs).isSubset(of: articleIDs),
                "Wiki record has dangling references")
            try record.review.validate()
            for kind in record.kinds {
                let key = WikiSchema.Resource(resourceID: record.resourceID, kind: kind)
                try WikiSchema.require(indices.updateValue(index, forKey: key) == nil, "Wiki inventory repeats a registry resource")
                for alias in record.aliases where alias.contains(":") {
                    let key = kind.rawValue + "|" + alias
                    try WikiSchema.require(aliases[key] == nil || aliases[key] == record.resourceID, "Wiki alias has conflicting targets")
                    aliases[key] = record.resourceID
                }
            }
        }
        for (alias, target) in aliases {
            let parts = alias.split(separator: "|", maxSplits: 1)
            let key = WikiSchema.Resource(resourceID: String(parts[1]), kind: WikiSchema.Kind(rawValue: String(parts[0]))!)
            try WikiSchema.require(indices[key] == nil || key.resourceID == target, "Wiki alias shadows another resource")
        }
        try WikiSchema.require(
            recipeIDs.count == recipes.count && Set(header.topics.map(\.articleID)).count == header.topics.count, "Wiki inventory repeats a recipe or topic")
        for recipe in recipes {
            try WikiSchema.require(WikiSchema.identifier(recipe.recipeRef) && WikiSchema.identifier(recipe.type), "Wiki recipe has an invalid identity")
            if let result = recipe.resultID {
                try WikiSchema.require(
                    indices[.init(resourceID: result, kind: .item)] != nil && (recipe.count ?? 0) > 0 && recipe.blocker == nil,
                    "Wiki recipe has an invalid fixed result")
            } else {
                try WikiSchema.require(recipe.count == nil && WikiSchema.text(recipe.blocker), "Dynamic Wiki recipe needs an explicit limitation")
            }
        }
        let outputs = Dictionary(grouping: recipes.filter { $0.resultID != nil }, by: { $0.resultID! })
        for record in records {
            let expected = record.kinds.contains(.item) ? Set((outputs[record.resourceID] ?? []).map(\.recipeRef)) : []
            try WikiSchema.require(Set(record.recipeRefs) == expected, "Wiki record omits recipes or borrows another resource's result")
        }
        for topic in header.topics {
            try WikiSchema.require(
                WikiSchema.identifier(topic.articleID) && WikiSchema.text(topic.title, limit: 256) && (topic.familyID.map(WikiSchema.identifier) ?? true),
                "Wiki topic has an invalid identity")
            try topic.review.validate()
        }
        self.header = header
        self.records = records
        self.recipes = recipes
        self.articleIDs = articleIDs
        self.indices = indices
        self.recipeIndices = Dictionary(uniqueKeysWithValues: recipes.enumerated().map { ($0.element.recipeRef, $0.offset) })
    }
}
