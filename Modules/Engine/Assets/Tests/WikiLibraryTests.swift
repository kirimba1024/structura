import CryptoKit
import Formats
import Foundation
import Synchronization
import TestSupport
import XCTest

@testable import Assets

final class WikiLibraryTests: XCTestCase {
    func testPreparedScopeVariantsAndReviewStatesStayExplicit() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        XCTAssertEqual(library.index.articles.count, 598)
        var resources = Set<WikiSchema.Resource>()
        for id in library.index.articles.keys.sorted(by: { (library.index.articles[$0]!, $0) < (library.index.articles[$1]!, $1) }) {
            let article = try XCTUnwrap(library.article(id))
            XCTAssertEqual(article.provenance.editorialState, .drafted)
            XCTAssertNil(article.provenance.reviewer)
            for resource in article.identity.resources {
                XCTAssertTrue(resources.insert(resource).inserted)
                let page = try XCTUnwrap(library.page(resource: resource))
                let record = try XCTUnwrap(library.manifest.record(resource))
                XCTAssertEqual(record.review.editorialState, .drafted)
                XCTAssertEqual(page.name, record.name)
                if page.preview.presentation != .unavailable { XCTAssertEqual(page.preview.resource, resource) }
                XCTAssertLessThanOrEqual(page.facts.count, 6)
                XCTAssertTrue(Set(record.recipeRefs).isSubset(of: Set(page.recipes.map(\.recipeRef))))
                XCTAssertFalse(page.article.summary.isEmpty)
                XCTAssertNotNil(page.summary, resource.resourceID)
                XCTAssertFalse(page.obtaining.isEmpty)
                XCTAssertFalse(page.related.contains { $0.reason == "Explore a related resource." })
                XCTAssertFalse(page.related.contains { $0.reason == "Open the related ingredient, recipe or interaction." })
                for link in page.related {
                    if let resource = link.resource { XCTAssertEqual(library.manifest.record(resource)?.articleID, link.articleID) }
                }
            }
        }
        XCTAssertEqual(resources.count, 2562)
        let bamboo = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:bamboo_planks", kind: .block)))
        XCTAssertEqual(bamboo.facts.first { $0.id == "yield" }?.value.number, 2)
        let warped = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:warped_planks", kind: .item)))
        XCTAssertEqual(warped.facts.first { $0.id == "fire" }?.value.text, "Does not catch fire")
        XCTAssertEqual(warped.facts.first { $0.id == "fuel" }?.value.text, "Cannot fuel a furnace")
        XCTAssertNil(try library.page(resource: .init(resourceID: "mod:oak_planks", kind: .block)))
        XCTAssertNil(try library.page(resource: .init(resourceID: "minecraft:skeleton", kind: .item)))
        XCTAssertNil(try WikiLibrary.bundled(clientVersion: "26.3"))
    }

    func testEveryPreparedRecipeAndTagAlternativeMatchesTheInstalledClient() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let archive = try ZipArchive(url: MinecraftClient.jar("1.21.1"))
        var seen = Set<String>()
        for file in library.index.files.keys.sorted() {
            for id in library.index.articles.keys.filter({ library.index.articles[$0] == file }).sorted() {
                for recipe in try XCTUnwrap(library.article(id)).recipes where seen.insert(recipe.recipeRef).inserted {
                    let raw = try XCTUnwrap(
                        try JSONSerialization.jsonObject(with: XCTUnwrap(archive.read("data/minecraft/recipe/" + recipe.recipeRef.dropFirst(10) + ".json")))
                            as? [String: Any])
                    var expected: [Int: [String]] = [:]
                    func ingredient(_ raw: Any) -> [String] {
                        if let values = raw as? [Any] { return values.flatMap(ingredient) }
                        let value = raw as! [String: String]
                        return value["item"].map { [$0] } ?? ["#" + value["tag"]!]
                    }
                    if raw["result"] == nil {
                        XCTAssertEqual(recipe.state, .dynamic)
                        XCTAssertEqual(recipe.layout, .special)
                        XCTAssertNil(recipe.result)
                        XCTAssertTrue(recipe.slots.isEmpty)
                        XCTAssertNotNil(recipe.blocker)
                        continue
                    }
                    XCTAssertEqual(recipe.state, .resolved)
                    let output = try XCTUnwrap(raw["result"] as? [String: Any])
                    XCTAssertEqual(recipe.result?.resourceID, output["id"] as? String, recipe.recipeRef)
                    XCTAssertEqual(recipe.result?.count, output["count"] as? Int ?? 1, recipe.recipeRef)
                    let type = raw["type"] as! String
                    if let pattern = raw["pattern"] as? [String], let keys = raw["key"] as? [String: Any] {
                        XCTAssertEqual(recipe.layout, .grid)
                        XCTAssertEqual(recipe.width, pattern[0].count)
                        XCTAssertEqual(recipe.height, pattern.count)
                        for (row, line) in pattern.enumerated() {
                            for (column, char) in line.enumerated() where char != " " {
                                expected[row * line.count + column] = ingredient(keys[String(char)]!)
                            }
                        }
                    } else if let inputs = raw["ingredients"] as? [Any] {
                        XCTAssertEqual(recipe.layout, .shapeless)
                        expected = Dictionary(uniqueKeysWithValues: inputs.enumerated().map { ($0.offset, ingredient($0.element)) })
                    } else if type == "minecraft:smithing_transform" {
                        XCTAssertEqual(recipe.layout, .smithing)
                        expected = Dictionary(
                            uniqueKeysWithValues: ["template", "base", "addition"].enumerated().map { ($0.offset, ingredient(raw[$0.element]!)) })
                    } else {
                        XCTAssertEqual(recipe.layout, .single)
                        expected[0] = ingredient(try XCTUnwrap(raw["ingredient"]))
                        XCTAssertEqual(recipe.cookingTicks, raw["cookingtime"] as? Int)
                    }
                    let actual = Dictionary(
                        uniqueKeysWithValues: recipe.slots.map { ($0.index, $0.alternatives.map { ($0.kind == .tag ? "#" : "") + $0.resourceID }) })
                    XCTAssertEqual(actual, expected, recipe.recipeRef)
                    for slot in recipe.slots {
                        XCTAssertTrue(slot.alternatives.allSatisfy { $0.count == 1 })
                        XCTAssertFalse(library.ingredients(slot).isEmpty)
                    }
                }
            }
        }
        XCTAssertEqual(seen, Set(library.manifest.recipes.map(\.recipeRef)))
        func members(_ tag: String, seen: Set<String> = []) throws -> Set<String> {
            XCTAssertFalse(seen.contains(tag))
            let native = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: XCTUnwrap(archive.read("data/minecraft/tags/item/" + tag.dropFirst(10) + ".json"))) as? [String: Any])
            var items = Set<String>()
            for entry in native["values"] as! [Any] {
                let value = entry as? String ?? (entry as! [String: Any])["id"] as! String
                if value.hasPrefix("#") { items.formUnion(try members(String(value.dropFirst()), seen: seen.union([tag]))) } else { items.insert(value) }
            }
            return items
        }
        for (tag, items) in library.index.ingredientTags ?? [:] { XCTAssertEqual(Set(items), try members(tag), tag) }
    }

    func testCacheKeepsOnlyTwoBatchesAndChecksCancellationEvenOnAHit() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let reads = Mutex<[String: Int]>([:])
        var files: [String: Data] = [:]
        var routes: [String: String] = [:]
        var descriptors: [String: WikiLibrary.File] = [:]
        let ids = Array(original.index.articles.keys.sorted().prefix(3))
        for (i, id) in ids.enumerated() {
            let name = "articles/test-\(i).json"
            let data = try JSONEncoder().encode([XCTUnwrap(original.article(id))])
            files[name] = data
            routes[id] = name
            descriptors[name] = .init(bytes: data.count, sha256: hash(data))
        }
        let bytes = files
        let library = try WikiLibrary(
            index: .init(
                schemaVersion: 1, clientVersion: "1.21.1", clientSHA256: original.index.clientSHA256, files: descriptors, articles: routes,
                ingredientTags: original.index.ingredientTags), manifest: original.manifest
        ) { name in
            reads.withLock { $0[name, default: 0] += 1 }
            return bytes[name]!
        }
        for _ in 0..<50 {
            _ = try library.article(ids[0])
            _ = try library.article(ids[1])
        }
        _ = try library.article(ids[0])
        _ = try library.article(ids[2])
        _ = try library.article(ids[1])
        XCTAssertEqual(reads.withLock { $0[routes[ids[0]]!] }, 1)
        XCTAssertEqual(reads.withLock { $0[routes[ids[1]]!] }, 2)
        XCTAssertEqual(reads.withLock { $0[routes[ids[2]]!] }, 1)
        XCTAssertThrowsError(try library.article(ids[1], check: { throw CancellationError() }))
        XCTAssertEqual(reads.withLock { $0.values.reduce(0, +) }, 4)
    }

    func testVariantMethodsTypedRelatedTargetsAndTechnicalLimitsStaySpecific() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let sign = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:oak_wall_sign", kind: .block)))
        let mounting = try XCTUnwrap(sign.facts.first { $0.id == "attachment" }?.value.text)
        XCTAssertTrue(mounting.contains("side"))
        XCTAssertTrue(sign.obtaining.contains { $0.method == "Placement" })
        XCTAssertEqual(sign.recipes.first?.recipeRef, "minecraft:oak_sign")
        let egg = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:chicken_spawn_egg", kind: .item)))
        XCTAssertEqual(egg.related.first?.resource, .init(resourceID: "minecraft:chicken", kind: .entity))
        XCTAssertEqual(egg.related.first?.articleID, "minecraft:entity/chicken")
        let wood = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:oak_wood", kind: .block)))
        XCTAssertTrue(wood.obtaining.first?.summary.lowercased().contains("craft") == true)
        let air = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:air", kind: .block)))
        XCTAssertEqual(air.preview.presentation, .unavailable)
        XCTAssertNotNil(air.preview.blocker)
        let slime = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:slime", kind: .entity)))
        XCTAssertNil(slime.facts.first { $0.id == "health" }?.value.number)
        let smithing = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:netherite_pickaxe", kind: .item)))
        XCTAssertEqual(smithing.recipes.first?.layout, .smithing)
        let food = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:cooked_beef", kind: .item)))
        XCTAssertEqual(food.facts.first { $0.id == "food" }?.value.number, 8)
        XCTAssertTrue(food.recipes.contains { $0.layout == .single && $0.cookingTicks != nil })
        let wheat = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:wheat", kind: .item)))
        XCTAssertEqual(wheat.name, "Wheat")
        XCTAssertEqual(wheat.facts.first { $0.id == "use0" }?.title, "Food recipes")
        let crop = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:wheat", kind: .block)))
        XCTAssertNil(crop.facts.first { $0.id == "mining" })
        XCTAssertNotNil(try library.page(articleID: "minecraft:topic/crafting"))
    }

    func testAlteredBytesAndMissingTagGroupsCannotBecomeCachedPages() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let reads = Mutex(0)
        let library = try WikiLibrary(index: original.index, manifest: original.manifest) { _ in
            reads.withLock { $0 += 1 }
            return Data("[]".utf8)
        }
        for _ in 0..<2 { XCTAssertThrowsError(try library.article("minecraft:topic/planks")) }
        XCTAssertEqual(reads.withLock { $0 }, 2)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original.index)) as? [String: Any])
        raw["ingredientTags"] = [:] as [String: [String]]
        let index = try JSONDecoder().decode(WikiLibrary.Index.self, from: JSONSerialization.data(withJSONObject: raw))
        let root = try XCTUnwrap(AssetsResources.bundle.url(forResource: "manifest", withExtension: "json", subdirectory: "Wiki")).deletingLastPathComponent()
        let missing = try WikiLibrary(index: index, manifest: original.manifest) { try Data(contentsOf: root.appendingPathComponent($0)) }
        XCTAssertThrowsError(try missing.article("minecraft:topic/planks"))
    }

    func testUnsafePathsWrongClientAndOversizedFilesAreRejectedBeforeReading() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let index = original.index
        for name in ["../articles/a.json", "articles/../../a.json", "articles/a.JSON", "articles/a/b.json"] {
            XCTAssertThrowsError(
                try WikiLibrary(
                    index: .init(
                        schemaVersion: 1, clientVersion: index.clientVersion, clientSHA256: index.clientSHA256,
                        files: [name: .init(bytes: 1, sha256: String(repeating: "a", count: 64))], articles: ["minecraft:topic/planks": name]),
                    manifest: original.manifest
                ) { _ in
                    XCTFail("Unsafe read")
                    return Data()
                })
        }
        XCTAssertThrowsError(
            try WikiLibrary(
                index: .init(schemaVersion: 1, clientVersion: "26.3", clientSHA256: index.clientSHA256, files: index.files, articles: index.articles),
                manifest: original.manifest
            ) { _ in Data() })
        let name = "articles/large.json"
        XCTAssertThrowsError(
            try WikiLibrary(
                index: .init(
                    schemaVersion: 1, clientVersion: index.clientVersion, clientSHA256: index.clientSHA256,
                    files: [name: .init(bytes: (512 << 10) + 1, sha256: String(repeating: "a", count: 64))], articles: ["minecraft:topic/planks": name]),
                manifest: original.manifest
            ) { _ in
                XCTFail("Oversized read")
                return Data()
            })
    }

    func testSharedFamilyLinksOmitTheCurrentResourceAndPreserveBlockAndItemTargets() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let id = "minecraft:topic/planks"
        let article = try XCTUnwrap(original.article(id))
        let links = [("oak_planks", "block"), ("spruce_planks", "block"), ("spruce_planks", "item")].map { name, kind in
            ["articleID": id, "reason": "A specific wood resource.", "resource": ["resourceID": "minecraft:" + name, "kind": kind]] as [String: Any]
        }
        let library = try relatedFixture(original, article: article, links: links)
        let oak = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:oak_planks", kind: .block)))
        XCTAssertEqual(
            oak.related.compactMap(\.resource),
            [
                .init(resourceID: "minecraft:spruce_planks", kind: .block), .init(resourceID: "minecraft:spruce_planks", kind: .item),
            ])
        XCTAssertEqual(Set(oak.related.map(\.id)).count, 2)
        let spruce = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:spruce_planks", kind: .block)))
        XCTAssertEqual(
            spruce.related.compactMap(\.resource),
            [
                .init(resourceID: "minecraft:oak_planks", kind: .block), .init(resourceID: "minecraft:spruce_planks", kind: .item),
            ])
        XCTAssertEqual(try library.page(articleID: id)?.related.count, 3)
    }

    func testTwoAuthoredSpawnEggLinksKeepTheirOwnTypedTargets() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let article = try XCTUnwrap(original.article("minecraft:entity/chicken"))
        let other = WikiSchema.Resource(resourceID: "minecraft:zombie_spawn_egg", kind: .item)
        let own = WikiSchema.Resource(resourceID: "minecraft:chicken_spawn_egg", kind: .item)
        let record = try XCTUnwrap(original.manifest.record(other))
        let links: [[String: Any]] = [own, other].map { target in
            [
                "articleID": record.articleID, "resource": ["resourceID": target.resourceID, "kind": target.kind.rawValue],
                "reason": "An authored comparison with " + target.resourceID,
            ]
        }
        let library = try relatedFixture(original, article: article, links: links)
        let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:chicken", kind: .entity)))
        XCTAssertEqual(page.related.compactMap(\.resource), [own, other])
        XCTAssertEqual(Set(page.related.map(\.id)).count, 2)
        XCTAssertEqual(Set(page.related.map(\.articleID)).count, 1)
        let withoutOwn = try relatedFixture(original, article: article, links: Array(links.dropFirst()))
        XCTAssertEqual(
            try withoutOwn.page(resource: .init(resourceID: "minecraft:chicken", kind: .entity))?.related.compactMap(\.resource), [other])
    }

    private func relatedFixture(_ original: WikiLibrary, article: WikiSchema.Article, links: [[String: Any]]) throws -> WikiLibrary {
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(article)) as? [String: Any])
        raw["related"] = links
        var variants = raw["variantFacts"] as! [[String: Any]]
        for index in variants.indices { variants[index].removeValue(forKey: "related") }
        raw["variantFacts"] = variants
        let data = try JSONSerialization.data(withJSONObject: [raw])
        let file = "articles/related-fixture.json"
        return try WikiLibrary(
            index: .init(
                schemaVersion: 1, clientVersion: "1.21.1", clientSHA256: original.index.clientSHA256,
                files: [file: .init(bytes: data.count, sha256: hash(data))], articles: [article.identity.articleID: file],
                ingredientTags: original.index.ingredientTags), manifest: original.manifest
        ) { _ in data }
    }

    private func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
