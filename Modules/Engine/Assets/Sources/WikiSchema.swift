import Foundation
import WorldModel

package enum WikiSchema {
    package enum Kind: String, Codable, CaseIterable, Hashable, Sendable { case block, item, entity, effect }
    package struct Resource: Codable, Hashable, Sendable {
        package let resourceID: String
        package let kind: Kind
        package init(resourceID: String, kind: Kind) {
            self.resourceID = resourceID
            self.kind = kind
        }
    }
    package enum EditorialState: String, Codable, Sendable {
        case unassigned
        case researching
        case drafted
        case editorialReviewed = "editorial-reviewed"
        case visualReviewed = "visual-reviewed"
        case accepted
        case blocked
    }
    package enum VisualState: String, Codable, Sendable { case unreviewed, reviewed, failed }
    package struct Source: Codable, Sendable {
        package let title: String
        package let url: URL
        package let revision: String
        package let readAt: String
        package let license: String
        package let attribution: String
    }
    package struct Review: Codable, Sendable {
        package let editorialState: EditorialState
        package let visualState: VisualState
        package let sources: [Source]
        package let batchID: String?
        package let author: String?
        package let reviewer: String?
        package let visualEvidence: [String]?
        package let blocker: String?

        package func validate() throws {
            try require(sources.count <= 64, "Too many Wiki sources")
            for source in sources {
                try require(
                    source.url.scheme == "https" && source.url.host != nil
                        && [source.title, source.revision, source.readAt, source.license, source.attribution].allSatisfy { text($0) },
                    "Wiki source has incomplete provenance")
            }
            if editorialState == .blocked {
                try require(text(blocker), "Blocked Wiki work needs a reason")
            } else {
                try require(blocker == nil, "Only blocked Wiki work may carry a blocker")
            }
            if editorialState == .unassigned {
                try require(
                    batchID == nil && author == nil && reviewer == nil && sources.isEmpty && visualState == .unreviewed && (visualEvidence ?? []).isEmpty,
                    "Unassigned Wiki work contains review claims")
            } else if editorialState != .blocked {
                try require(text(batchID) && text(author), "Assigned Wiki work needs its batch and author")
            }
            if [.drafted, .editorialReviewed, .visualReviewed, .accepted].contains(editorialState) {
                try require(!sources.isEmpty, "Drafted Wiki work needs checked sources")
            }
            if [.editorialReviewed, .visualReviewed, .accepted].contains(editorialState) {
                try require(text(reviewer) && reviewer?.lowercased() != author?.lowercased(), "Wiki review must be independent")
            }
            if visualState == .reviewed {
                try require(
                    !(visualEvidence ?? []).isEmpty && (visualEvidence ?? []).allSatisfy { text($0) },
                    "Visual Wiki review needs evidence")
            }
            if [.visualReviewed, .accepted].contains(editorialState) {
                try require(visualState == .reviewed, "Accepted Wiki work needs editorial and visual review")
            }
        }
    }
    package struct Identity: Codable, Sendable {
        package let articleID: String
        package let name: String
        package let type: String
        package let resources: [Resource]
        package let familyID: String?
    }
    package struct Applicability: Codable, Sendable {
        package let edition: String
        package let clientVersions: [String]
        package let differences: [String]
    }
    package struct Preview: Codable, Sendable {
        package enum Presentation: String, Codable, Sendable { case model, icon, unavailable }
        package let presentation: Presentation
        package let resource: Resource?
        package let blocker: String?
    }
    package struct Value: Codable, Sendable {
        package let text: String?
        package let number: Double?
        package let unit: String?
    }
    package struct Fact: Codable, Sendable {
        package let id: String
        package let title: String
        package let value: Value
        package let icon: Resource?
        package let sourceRefs: [Int]
    }
    package struct Obtaining: Codable, Sendable {
        package let method: String
        package let summary: String
        package let recipeRefs: [String]
        package let sourceRefs: [Int]
    }
    package struct Recipe: Codable, Sendable {
        package enum State: String, Codable, Sendable { case resolved, dynamic, unsupported }
        package enum Layout: String, Codable, Sendable { case grid, shapeless, single, smithing, special }
        package enum Origin: String, Codable, Sendable { case client, world }
        package struct Ingredient: Codable, Sendable {
            package enum Kind: String, Codable, Sendable { case item, tag }
            package let kind: Kind
            package let resourceID: String
            package let count: Int
        }
        package struct Slot: Codable, Sendable {
            package let index: Int
            package let alternatives: [Ingredient]
        }
        package struct Result: Codable, Sendable {
            package let resourceID: String
            package let count: Int
        }
        package let recipeRef: String
        package let state: State
        package let origin: Origin
        package let worldDataSHA256: String?
        package let layout: Layout
        package let width: Int?
        package let height: Int?
        package let slots: [Slot]
        package let result: Result?
        package let blocker: String?
        package let cookingTicks: Int?
    }
    package struct Variant: Codable, Sendable {
        package let resource: Resource
        package var summary: String? = nil
        package let facts: [Fact]
        package let preview: Preview?
        package let recipeRefs: [String]
        package let obtaining: [Obtaining]?
        package let related: [Related]?
    }
    package struct Details: Codable, Sendable {
        package let title: String
        package let paragraphs: [String]
        package let sourceRefs: [Int]
    }
    package struct Related: Codable, Sendable, Identifiable {
        package let articleID: String
        package let reason: String
        package let resource: Resource?

        package var id: String { resource.map { $0.kind.rawValue + ":" + $0.resourceID } ?? articleID }
    }
    package struct Article: Codable, Sendable {
        package let schemaVersion: Int
        package let identity: Identity
        package let appliesTo: Applicability
        package let summary: String
        package let preview: Preview
        package let keyFacts: [Fact]
        package let obtaining: [Obtaining]
        package let recipes: [Recipe]
        package let variantFacts: [Variant]
        package let details: [Details]
        package let related: [Related]
        package let editorialVersion: String
        package let provenance: Review
    }

    package static func identifier(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, value.utf8.count <= 256,
            !parts[1].hasPrefix("/"), !parts[1].hasSuffix("/"), !value.contains(".."), !value.contains("//")
        else { return false }
        let namespace = Set("abcdefghijklmnopqrstuvwxyz0123456789_.-".utf8)
        return parts[0].utf8.allSatisfy { namespace.contains($0) } && parts[1].utf8.allSatisfy { namespace.contains($0) || $0 == 47 }
    }

    static func text(_ value: String?, limit: Int = 4096) -> Bool {
        value.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= limit } ?? false
    }

    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw WorldError.invalid(message) }
    }
}

extension WikiSchema.Article {
    package func facts(for resource: WikiSchema.Resource) -> [WikiSchema.Fact] {
        var result = keyFacts
        for fact in variantFacts.first(where: { $0.resource == resource })?.facts ?? [] {
            if let index = result.firstIndex(where: { $0.id == fact.id }) { result[index] = fact } else { result.append(fact) }
        }
        return result
    }

    package func validate(in manifest: WikiManifest) throws {
        let articles = manifest.articleIDs
        try WikiSchema.require(
            schemaVersion == 1 && appliesTo.edition == manifest.header.edition && appliesTo.clientVersions.contains(manifest.header.clientVersion),
            "Wiki article does not apply to this client")
        try WikiSchema.require(
            articles.contains(identity.articleID) && WikiSchema.text(identity.name, limit: 256) && WikiSchema.text(identity.type, limit: 256)
                && WikiSchema.text(summary, limit: 320) && WikiSchema.text(editorialVersion, limit: 128),
            "Wiki article has an invalid identity or summary")
        try provenance.validate()
        try WikiSchema.require(
            Set(identity.resources).count == identity.resources.count && identity.resources.count <= 256,
            "Wiki article repeats a resource or exceeds its scope")
        try WikiSchema.require(
            !identity.resources.isEmpty || manifest.header.topics.contains { $0.articleID == identity.articleID },
            "A resource article needs its explicit scope")
        for resource in identity.resources {
            let record = manifest.record(resource)
            try WikiSchema.require(
                record?.articleID == identity.articleID && record?.familyID == identity.familyID,
                "Wiki article borrows another resource or family")
            if provenance.editorialState == .accepted {
                try WikiSchema.require(record?.review.editorialState == .accepted, "An accepted article does not accept unchecked variants")
            }
        }
        func sources(_ refs: [Int]) throws {
            try WikiSchema.require(
                !refs.isEmpty && Set(refs).count == refs.count && refs.allSatisfy { provenance.sources.indices.contains($0) },
                "Wiki content has missing source references")
        }
        func resource(_ value: WikiSchema.Resource) throws {
            try WikiSchema.require(manifest.record(value) != nil, "Wiki content refers to an unknown registry resource")
        }
        func preview(_ value: WikiSchema.Preview) throws {
            if let reference = value.resource { try resource(reference) }
            if value.presentation == .unavailable {
                try WikiSchema.require(WikiSchema.text(value.blocker), "An unavailable Wiki preview needs a reason")
            } else {
                try WikiSchema.require(value.resource != nil && value.blocker == nil, "Wiki preview needs its exact resource")
            }
        }
        func facts(_ values: [WikiSchema.Fact], limit: Int) throws {
            try WikiSchema.require(values.count <= limit && Set(values.map(\.id)).count == values.count, "Wiki facts exceed their limit or repeat a key")
            for fact in values {
                try WikiSchema.require(WikiSchema.text(fact.id, limit: 64) && WikiSchema.text(fact.title, limit: 128), "Wiki fact needs a key and title")
                let value = fact.value
                try WikiSchema.require((value.text != nil) != (value.number != nil), "Wiki fact needs one typed value")
                if let number = value.number {
                    try WikiSchema.require(number.isFinite && WikiSchema.text(value.unit, limit: 64), "A numeric Wiki fact needs a finite value and unit")
                } else {
                    try WikiSchema.require(WikiSchema.text(value.text, limit: 512), "Wiki text fact is empty or too long")
                }
                if let icon = fact.icon { try resource(icon) }
                try sources(fact.sourceRefs)
            }
        }
        func recipeRefs(_ values: [String]) throws {
            try WikiSchema.require(
                Set(values).count == values.count && values.allSatisfy { manifest.recipe($0) != nil }, "Wiki content has dangling recipe references")
        }
        func methods(_ values: [WikiSchema.Obtaining]) throws {
            try WikiSchema.require(values.count <= 12, "Wiki obtaining methods exceed their limit")
            for method in values {
                try WikiSchema.require(
                    WikiSchema.text(method.method, limit: 128) && WikiSchema.text(method.summary, limit: 512), "Wiki obtaining method is incomplete")
                try sources(method.sourceRefs)
                try recipeRefs(method.recipeRefs)
            }
        }
        func links(_ values: [WikiSchema.Related], from source: WikiSchema.Resource? = nil) throws {
            try WikiSchema.require(values.count <= 8 && Set(values.map(\.id)).count == values.count, "Wiki related links repeat or exceed their limit")
            for link in values {
                try WikiSchema.require(
                    articles.contains(link.articleID) && WikiSchema.text(link.reason, limit: 256)
                        && (link.articleID != identity.articleID || (link.resource != nil && link.resource != source)),
                    "Wiki article has invalid related links")
                if let target = link.resource {
                    try WikiSchema.require(manifest.record(target)?.articleID == link.articleID, "Wiki related link borrows another resource or kind")
                }
            }
        }
        try preview(self.preview)
        try facts(keyFacts, limit: 6)
        try WikiSchema.require(
            obtaining.count <= 12 && recipes.count <= 256 && variantFacts.count <= 256 && details.count <= 16 && related.count <= 8,
            "Wiki article exceeds its section limits")
        try methods(obtaining)
        try WikiSchema.require(Set(recipes.map(\.recipeRef)).count == recipes.count, "Wiki article repeats a recipe")
        for recipe in recipes {
            guard let native = manifest.recipe(recipe.recipeRef) else { throw WorldError.invalid("Unknown Wiki recipe") }
            try WikiSchema.require(
                recipe.cookingTicks.map { (1...72_000).contains($0) && recipe.layout == .single } ?? true, "Wiki recipe has an invalid cooking duration")
            if recipe.origin == .world {
                try WikiSchema.require(recipe.worldDataSHA256?.count == 64, "A world recipe needs its data snapshot")
            } else {
                try WikiSchema.require(recipe.worldDataSHA256 == nil, "A reference recipe cannot claim world data")
            }
            if recipe.state != .resolved {
                try WikiSchema.require(
                    WikiSchema.text(recipe.blocker) && recipe.result == nil && recipe.slots.isEmpty && (recipe.state != .dynamic || native.resultID == nil),
                    "An unresolved Wiki recipe needs an honest limitation")
                continue
            }
            guard let output = recipe.result else { throw WorldError.invalid("A resolved Wiki recipe needs a result") }
            try resource(.init(resourceID: output.resourceID, kind: .item))
            try WikiSchema.require(
                output.count > 0 && recipe.blocker == nil && !recipe.slots.isEmpty && recipe.slots.count <= 9
                    && Set(recipe.slots.map(\.index)).count == recipe.slots.count, "Wiki recipe has invalid slots or result")
            if recipe.origin == .client {
                try WikiSchema.require(native.resultID == output.resourceID && native.count == output.count, "Wiki recipe contradicts the client result")
            }
            var slotCount = 9
            switch recipe.layout {
            case .grid:
                guard let width = recipe.width, let height = recipe.height, (1...3).contains(width), (1...3).contains(height) else {
                    throw WorldError.invalid("Wiki recipe grid exceeds 3 by 3")
                }
                slotCount = width * height
            case .single: slotCount = 1
            case .smithing: slotCount = 3
            case .shapeless, .special: break
            }
            for slot in recipe.slots {
                try WikiSchema.require(
                    (0..<slotCount).contains(slot.index) && !slot.alternatives.isEmpty && slot.alternatives.count <= 256,
                    "Wiki recipe has an empty or invalid ingredient slot")
                for ingredient in slot.alternatives {
                    try WikiSchema.require(
                        WikiSchema.identifier(ingredient.resourceID) && ingredient.count > 0, "Wiki ingredient has an invalid identity or count")
                    if ingredient.kind == .item { try resource(.init(resourceID: ingredient.resourceID, kind: .item)) }
                }
            }
        }
        try WikiSchema.require(Set(variantFacts.map(\.resource)).count == variantFacts.count, "Wiki article repeats variant facts")
        let preparedRecipes = Set(recipes.map(\.recipeRef))
        for variant in variantFacts {
            try WikiSchema.require(identity.resources.contains(variant.resource), "Wiki variant is outside the article scope")
            if let summary = variant.summary { try WikiSchema.require(WikiSchema.text(summary, limit: 320), "Wiki resource summary is empty or too long") }
            try facts(variant.facts, limit: 32)
            try WikiSchema.require(
                self.facts(for: variant.resource).count <= 6, "Wiki variant needs a compact main fact list; move secondary information to Details")
            try recipeRefs(variant.recipeRefs)
            try WikiSchema.require(Set(variant.recipeRefs).isSubset(of: preparedRecipes), "Wiki variant refers to a recipe outside its article")
            if let obtaining = variant.obtaining { try methods(obtaining) }
            if let related = variant.related { try links(related, from: variant.resource) }
            if let image = variant.preview {
                try preview(image)
                try WikiSchema.require(image.resource == nil || image.resource == variant.resource, "Wiki variant preview borrows another resource")
            }
        }
        for section in details {
            try WikiSchema.require(
                WikiSchema.text(section.title, limit: 128) && !section.paragraphs.isEmpty && section.paragraphs.count <= 16
                    && section.paragraphs.allSatisfy { WikiSchema.text($0) }, "Wiki details section is incomplete or too long")
            try sources(section.sourceRefs)
        }
        try links(related)
    }
}
