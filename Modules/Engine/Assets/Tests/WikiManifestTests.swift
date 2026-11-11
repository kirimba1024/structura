import CryptoKit
import Formats
import Foundation
import TestSupport
import XCTest

@testable import Assets

final class WikiManifestTests: XCTestCase {
    func testBundledInventoryExactlyMatchesTheFourIndependentRegistries() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let expected = try JSONDecoder().decode(
            [String: [String]].self,
            from: Data(
                contentsOf:
                    TestResources.repositoryURL("fixtures/client-resource-ids-1.21.1.json")))
        for kind in WikiSchema.Kind.allCases {
            XCTAssertEqual(Set(manifest.records.filter { $0.kinds.contains(kind) }.map(\.resourceID)), Set(expected[kind.rawValue]!))
        }
        XCTAssertEqual(manifest.uniqueResourceCount, 1620)
        XCTAssertEqual(manifest.records.count, 1649)
        XCTAssertEqual(manifest.registryCounts.values.reduce(0, +), 2562)
        XCTAssertEqual(manifest.plannedArticleCount, 598)
        XCTAssertEqual(manifest.records.filter { $0.review.editorialState == .drafted }.count, 1649)
        XCTAssertTrue(manifest.records.allSatisfy { $0.review.editorialState == .drafted && $0.review.reviewer == nil })
        XCTAssertEqual(manifest.header.topics.filter { $0.review.editorialState == .drafted }.count, 131)
        XCTAssertEqual(manifest.header.registrySHA256, try sha(Data(contentsOf: TestResources.repositoryURL("fixtures/client-resource-ids-1.21.1.json"))))
        XCTAssertEqual(
            manifest.header.entityAliasesSHA256,
            try sha(Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Minecraft/Sources/EntityIdentifier.swift"))))
        XCTAssertEqual(manifest.header.clientSHA256, try CreativeCatalog.bundled(version: "1.21.1")?.clientSHA256)
    }

    func testAllCurrentClientBookTargetsAndAliasesRemainReachable() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let guide = try ResourceGuide.load(ZipArchive(url: MinecraftClient.jar("1.21.1")))
        XCTAssertEqual(Set(guide.entries.map(\.id)), Set(manifest.records.map(\.resourceID)))
        for entry in guide.entries {
            for kind in entry.kinds {
                let record = manifest.record(.init(resourceID: entry.id, kind: try XCTUnwrap(WikiSchema.Kind(rawValue: kind))))
                XCTAssertNotNil(record, entry.id + " " + kind)
                XCTAssertTrue(try XCTUnwrap(record).bookTitles.contains(entry.name), entry.id)
            }
            for alias in entry.aliases {
                XCTAssertTrue(manifest.bookTargets(alias).contains { $0.resourceID == entry.id }, alias)
            }
        }
        XCTAssertEqual(manifest.bookTargets("minecraft:killer_bunny", kind: .entity).map(\.resourceID), ["minecraft:rabbit"])
        XCTAssertTrue(manifest.bookTargets("minecraft:killer_bunny", kind: .item).isEmpty)
        XCTAssertEqual(manifest.bookTargets("Falling %s", kind: .entity).map(\.resourceID), ["minecraft:falling_block"])
        XCTAssertEqual(manifest.bookTargets("Wheat", kind: .item).map(\.resourceID), ["minecraft:wheat"])
        XCTAssertTrue(try XCTUnwrap(manifest.record(.init(resourceID: "minecraft:wheat", kind: .block))).bookTitles.contains("Wheat Crops"))
        XCTAssertTrue(Set(["Planks", "Fence Gate", "Crafting"]).isSubset(of: Set(manifest.header.topics.map(\.title))))
    }

    func testSameIdentifierInDifferentRegistriesDoesNotShareAnArticle() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let cases: [(String, WikiSchema.Kind, WikiSchema.Kind)] = [
            ("minecraft:wither", .entity, .effect),
            ("minecraft:chicken", .entity, .item), ("minecraft:tnt", .entity, .block),
        ]
        for (id, first, second) in cases {
            let a = try XCTUnwrap(manifest.record(.init(resourceID: id, kind: first)))
            let b = try XCTUnwrap(manifest.record(.init(resourceID: id, kind: second)))
            XCTAssertNotEqual(a.articleID, b.articleID)
        }
        XCTAssertEqual(manifest.record(.init(resourceID: "minecraft:chicken", kind: .item))?.name, "Raw Chicken")
        XCTAssertEqual(manifest.record(.init(resourceID: "minecraft:chicken", kind: .entity))?.name, "Chicken")
        XCTAssertNil(manifest.record(.init(resourceID: "example:chicken", kind: .entity)))
        XCTAssertNil(manifest.record(.init(resourceID: "chicken", kind: .entity)))
        XCTAssertNil(try WikiManifest.bundled(clientVersion: "26.3"))
    }

    func testRecipeInventoryIncludesAllFixedResultsAndExplicitDynamicCases() throws {
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let archive = try ZipArchive(url: MinecraftClient.jar("1.21.1"))
        let paths = archive.entries.keys.filter { $0.hasPrefix("data/minecraft/recipe/") && $0.hasSuffix(".json") }
        XCTAssertEqual(Set(manifest.recipes.map(\.recipeRef)), Set(paths.map { "minecraft:" + $0.dropFirst("data/minecraft/recipe/".count).dropLast(5) }))
        XCTAssertEqual(manifest.recipes.count, 1290)
        XCTAssertEqual(manifest.recipes.filter { $0.resultID == nil }.count, 32)
        for recipe in manifest.recipes {
            let raw = try XCTUnwrap(
                try JSONSerialization.jsonObject(
                    with: XCTUnwrap(archive.read("data/minecraft/recipe/" + recipe.recipeRef.dropFirst("minecraft:".count) + ".json"))) as? [String: Any])
            let output = raw["result"] as? [String: Any]
            XCTAssertEqual(recipe.type, raw["type"] as? String)
            XCTAssertEqual(recipe.resultID, raw["result"] as? String ?? output?["id"] as? String ?? output?["item"] as? String)
        }
        let plank = try XCTUnwrap(manifest.record(.init(resourceID: "minecraft:oak_planks", kind: .block)))
        XCTAssertEqual(plank.articleID, "minecraft:topic/planks")
        XCTAssertEqual(plank.variantID, "minecraft:oak_planks")
        XCTAssertTrue(plank.recipeRefs.contains("minecraft:oak_planks"))
        XCTAssertEqual(Set(manifest.records.flatMap(\.recipeRefs)), Set(manifest.recipes.filter { $0.resultID != nil }.map(\.recipeRef)))
        let pot = try XCTUnwrap(manifest.recipes.first { $0.recipeRef == "minecraft:decorated_pot" })
        XCTAssertNil(pot.resultID)
        XCTAssertNotNil(pot.blocker)
    }

    func testChangedBytesAreRejectedBeforeDecode() throws {
        let (header, files) = try input()
        XCTAssertThrowsError(
            try WikiManifest(header: header) { name in
                var bytes = files[name]!
                bytes.append(32)
                return bytes
            })
    }

    func testInvalidReferencesKindsAndAliasConflictsAreRejectedEvenWithFreshHashes() throws {
        let mutations: [(inout [[String: Any]]) -> Void] = [
            { $0.append($0[0]) },
            { $0[0]["relatedIDs"] = ["missing:article"] },
            { $0[0]["recipeRefs"] = ["minecraft:oak_planks"] },
            { $0[0]["kinds"] = ["entity", "effect"] },
            {
                $0[0]["aliases"] = ["minecraft:zombie"]
                $0[1]["aliases"] = ["minecraft:zombie"]
            },
        ]
        for mutate in mutations {
            XCTAssertThrowsError(try modified("entities.json", mutate: mutate))
        }
    }

    func testNamespaceIsPreservedWhenASeparateProfileAddsAResource() throws {
        let manifest = try modified("entities.json") {
            $0[0]["resourceID"] = "example:allay"
            $0[0]["variantID"] = "example:allay"
            $0[0]["articleID"] = "example:entity/allay"
        }
        XCTAssertNotNil(manifest.record(.init(resourceID: "example:allay", kind: .entity)))
        XCTAssertNil(manifest.record(.init(resourceID: "minecraft:allay", kind: .entity)))
    }

    private func input() throws -> (WikiManifest.Header, [String: Data]) {
        let url = try XCTUnwrap(AssetsResources.bundle.url(forResource: "manifest", withExtension: "json", subdirectory: "Wiki"))
        let header = try JSONDecoder().decode(WikiManifest.Header.self, from: Data(contentsOf: url))
        return (
            header,
            try Dictionary(
                uniqueKeysWithValues: header.files.keys.map { ($0, try Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent($0))) })
        )
    }

    private func modified(_ filename: String, mutate: (inout [[String: Any]]) -> Void) throws -> WikiManifest {
        var (header, files) = try input()
        var records = try XCTUnwrap(JSONSerialization.jsonObject(with: files[filename]!) as? [[String: Any]])
        mutate(&records)
        files[filename] = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(header)) as? [String: Any])
        raw["files"] = files.mapValues(sha)
        header = try JSONDecoder().decode(WikiManifest.Header.self, from: JSONSerialization.data(withJSONObject: raw))
        return try WikiManifest(header: header) { files[$0]! }
    }

    private func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
