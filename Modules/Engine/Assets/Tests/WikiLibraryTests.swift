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
        try library.validate()
        XCTAssertEqual(library.index.articles.count,3)
        var resources = Set<WikiSchema.Resource>()
        for id in library.index.articles.keys {
            let article = try XCTUnwrap(library.article(id))
            XCTAssertEqual(article.provenance.editorialState,.drafted)
            XCTAssertNil(article.provenance.reviewer)
            for resource in article.identity.resources {
                XCTAssertTrue(resources.insert(resource).inserted)
                let page = try XCTUnwrap(library.page(resource: resource)),record = try XCTUnwrap(library.manifest.record(resource))
                XCTAssertEqual(record.review.editorialState,.drafted)
                XCTAssertEqual(page.name,record.name)
                XCTAssertEqual(page.preview.resource,resource)
                XCTAssertLessThanOrEqual(page.facts.count,6)
                XCTAssertEqual(Set(page.recipes.map(\.recipeRef)),Set(record.recipeRefs))
            }
        }
        XCTAssertEqual(resources.count,45)
        let bamboo = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:bamboo_planks",kind: .block)))
        XCTAssertEqual(bamboo.facts.first { $0.id == "yield" }?.value.number,2)
        let warped = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:warped_planks",kind: .item)))
        XCTAssertEqual(warped.facts.first { $0.id == "fire" }?.value.text,"Does not catch fire")
        XCTAssertEqual(warped.facts.first { $0.id == "fuel" }?.value.text,"Cannot fuel a furnace")
        XCTAssertNil(try library.page(resource: .init(resourceID: "mod:oak_planks",kind: .block)))
        XCTAssertNil(try library.page(resource: .init(resourceID: "minecraft:skeleton",kind: .item)))
        XCTAssertNil(try WikiLibrary.bundled(clientVersion: "26.3"))
    }

    func testEveryPreparedRecipeAndTagAlternativeMatchesTheInstalledClient() throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1")),archive = try ZipArchive(url: MinecraftClient.jar("1.21.1"))
        var count = 0
        for id in library.index.articles.keys {
            for recipe in try XCTUnwrap(library.article(id)).recipes {
                let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(archive.read("data/minecraft/recipe/"+recipe.recipeRef.dropFirst(10)+".json"))) as? [String:Any])
                var expected: [Int:[String]] = [:]
                func ingredient(_ raw: Any) -> [String] {
                    if let values = raw as? [Any] { return values.flatMap(ingredient) }
                    let value = raw as! [String:String]
                    return value["item"].map { [$0] } ?? ["#"+value["tag"]!]
                }
                if let pattern = raw["pattern"] as? [String],let keys = raw["key"] as? [String:Any] {
                    XCTAssertEqual(recipe.layout,.grid); XCTAssertEqual(recipe.width,pattern[0].count); XCTAssertEqual(recipe.height,pattern.count)
                    for (row,line) in pattern.enumerated() { for (column,char) in line.enumerated() where char != " " {
                        expected[row*line.count+column] = ingredient(keys[String(char)]!)
                    } }
                } else {
                    XCTAssertEqual(recipe.layout,.shapeless)
                    expected = Dictionary(uniqueKeysWithValues: (raw["ingredients"] as! [Any]).enumerated().map { ($0.offset,ingredient($0.element)) })
                }
                let actual = Dictionary(uniqueKeysWithValues: recipe.slots.map { ($0.index,$0.alternatives.map { ($0.kind == .tag ? "#" : "")+$0.resourceID }) })
                XCTAssertEqual(actual,expected,recipe.recipeRef)
                for slot in recipe.slots {
                    XCTAssertTrue(slot.alternatives.allSatisfy { $0.count == 1 })
                    XCTAssertFalse(library.ingredients(slot).isEmpty)
                }
                count += 1
            }
        }
        XCTAssertEqual(count,22)
        for (tag,items) in library.index.ingredientTags ?? [:] {
            let native = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(archive.read("data/minecraft/tags/item/"+tag.dropFirst(10)+".json"))) as? [String:Any])
            XCTAssertEqual(Set(items),Set(native["values"] as! [String]),tag)
        }
    }

    func testCacheKeepsOnlyTwoBatchesAndChecksCancellationEvenOnAHit() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1")),reads = Mutex<[String:Int]>([:])
        var files: [String:Data] = [:],routes: [String:String] = [:],descriptors: [String:WikiLibrary.File] = [:]
        let ids = original.index.articles.keys.sorted()
        for (i,id) in ids.enumerated() {
            let name = "articles/test-\(i).json",data = try JSONEncoder().encode([XCTUnwrap(original.article(id))])
            files[name] = data; routes[id] = name
            descriptors[name] = .init(bytes: data.count,sha256: hash(data))
        }
        let bytes = files
        let library = try WikiLibrary(index: .init(schemaVersion: 1,clientVersion: "1.21.1",clientSHA256: original.index.clientSHA256,files: descriptors,articles: routes,ingredientTags: original.index.ingredientTags),manifest: original.manifest) { name in
            reads.withLock { $0[name,default: 0] += 1 }; return bytes[name]!
        }
        for _ in 0..<50 { _ = try library.article(ids[0]); _ = try library.article(ids[1]) }
        _ = try library.article(ids[0]); _ = try library.article(ids[2]); _ = try library.article(ids[1])
        XCTAssertEqual(reads.withLock { $0[routes[ids[0]]!] },1)
        XCTAssertEqual(reads.withLock { $0[routes[ids[1]]!] },2)
        XCTAssertEqual(reads.withLock { $0[routes[ids[2]]!] },1)
        XCTAssertThrowsError(try library.article(ids[1],check: { throw CancellationError() }))
        XCTAssertEqual(reads.withLock { $0.values.reduce(0,+) },4)
    }

    func testAlteredBytesAndMissingTagGroupsCannotBecomeCachedPages() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1")),reads = Mutex(0)
        let library = try WikiLibrary(index: original.index,manifest: original.manifest) { _ in reads.withLock { $0 += 1 }; return Data("[]".utf8) }
        for _ in 0..<2 { XCTAssertThrowsError(try library.article("minecraft:topic/planks")) }
        XCTAssertEqual(reads.withLock { $0 },2)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original.index)) as? [String:Any])
        raw["ingredientTags"] = [:] as [String:[String]]
        let index = try JSONDecoder().decode(WikiLibrary.Index.self,from: JSONSerialization.data(withJSONObject: raw))
        let root = try XCTUnwrap(AssetsResources.bundle.url(forResource: "manifest",withExtension: "json",subdirectory: "Wiki")).deletingLastPathComponent()
        let missing = try WikiLibrary(index: index,manifest: original.manifest) { try Data(contentsOf: root.appendingPathComponent($0)) }
        XCTAssertThrowsError(try missing.article("minecraft:topic/planks"))
    }

    func testUnsafePathsWrongClientAndOversizedFilesAreRejectedBeforeReading() throws {
        let original = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1")),index = original.index
        for name in ["../articles/a.json","articles/../../a.json","articles/a.JSON","articles/a/b.json"] {
            XCTAssertThrowsError(try WikiLibrary(index: .init(schemaVersion: 1,clientVersion: index.clientVersion,clientSHA256: index.clientSHA256,
                files: [name:.init(bytes: 1,sha256: String(repeating: "a",count: 64))],articles: ["minecraft:topic/planks":name]),manifest: original.manifest) { _ in XCTFail("Unsafe read"); return Data() })
        }
        XCTAssertThrowsError(try WikiLibrary(index: .init(schemaVersion: 1,clientVersion: "26.3",clientSHA256: index.clientSHA256,files: index.files,articles: index.articles),manifest: original.manifest) { _ in Data() })
        let name = "articles/large.json"
        XCTAssertThrowsError(try WikiLibrary(index: .init(schemaVersion: 1,clientVersion: index.clientVersion,clientSHA256: index.clientSHA256,
            files: [name:.init(bytes: (512 << 10)+1,sha256: String(repeating: "a",count: 64))],articles: ["minecraft:topic/planks":name]),manifest: original.manifest) { _ in XCTFail("Oversized read"); return Data() })
    }

    private func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x",$0) }.joined() }
}
