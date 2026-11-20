import Assets
import Formats
import Foundation
import TestSupport
import XCTest

final class ResourceLootReferenceTests: XCTestCase {
    private enum Stop: Error { case requested }

    func testNamedLegacyInlineAndRepeatedTablesKeepTheirOwnConditions() throws {
        let child = table([
            ["type": "minecraft:item", "name": "example:gem", "conditions": [["condition": "minecraft:survives_explosion"]]]
        ])
        let root = table([
            ["type": "minecraft:loot_table", "value": "example:child", "conditions": [["condition": "minecraft:killed_by_player"]]],
            ["type": "minecraft:loot_table", "name": "example:child"],
            ["type": "minecraft:loot_table", "value": child],
        ])
        let loot = try ResourceRecipes.loot(root, tables: { $0 == "example:child" ? child : nil })
        XCTAssertTrue(loot.found)
        XCTAssertTrue(loot.unresolved.isEmpty)
        XCTAssertEqual(loot.drops.map(\.identifier), ["example:gem", "example:gem"])
        XCTAssertEqual(loot.drops[0].conditions, ["Killed by a player", "Survives the explosion"])
        XCTAssertEqual(loot.drops[1].conditions, ["Survives the explosion"])
    }

    func testCyclesMissingAndKnownEmptyReferencesStayDifferentAndKeepValidDrops() throws {
        let child = table([
            ["type": "minecraft:item", "name": "minecraft:apple"],
            ["type": "minecraft:loot_table", "value": "example:cycle"],
        ])
        let root = table([
            ["type": "minecraft:loot_table", "value": "example:cycle"],
            ["type": "minecraft:loot_table", "value": "example:missing"],
            ["type": "minecraft:loot_table", "value": "example:empty"],
            ["type": "minecraft:tag", "name": "example:cyclic"],
        ])
        let loot = try ResourceRecipes.loot(
            root, tables: { $0 == "example:cycle" ? child : $0 == "example:empty" ? ["pools": []] : nil },
            tags: { $0 == "example:cyclic" ? ["values": ["minecraft:stick", "#example:cyclic", "#example:missing"]] : nil })
        XCTAssertEqual(Set(loot.drops.map(\.identifier)), ["minecraft:apple", "minecraft:stick"])
        XCTAssertEqual(
            Set(loot.unresolved),
            [
                "Cyclic loot table · example:cycle", "Missing loot table · example:missing", "Cyclic item tag · example:cyclic",
                "Missing item tag · example:missing",
            ])
        let empty = try ResourceRecipes.loot(table([["type": "minecraft:loot_table", "value": "example:empty"]]), tables: { _ in [:] })
        XCTAssertTrue(empty.found)
        XCTAssertTrue(empty.drops.isEmpty)
        XCTAssertTrue(empty.unresolved.isEmpty)
    }

    func testArchiveOverlaysMergeAndReplaceNestedTagsAcrossNamespacesAndFolderVersions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files: [[(String, [String: Any])]] = [
            [
                ("data/example/loot_tables/entities/test.json", table([["type": "minecraft:loot_table", "name": "other:shared"]])),
                (
                    "data/other/loot_table/shared.json",
                    table([["type": "minecraft:tag", "name": "other:items", "conditions": [["condition": "minecraft:killed_by_player"]]]])
                ),
                ("data/other/tags/items/items.json", ["values": ["minecraft:apple", "#other:nested"]]),
                ("data/other/tags/item/nested.json", ["values": ["minecraft:dirt"]]),
            ],
            [
                ("data/other/tags/item/items.json", ["values": ["minecraft:stick", ["id": "#other:optional", "required": false]]]),
                ("data/other/tags/item/nested.json", ["replace": true, "values": ["minecraft:diamond"]]),
            ],
        ]
        let urls = try files.enumerated().map { index, entries in
            let archive = try TestResources.archive(entries.map { ($0.0, try JSONSerialization.data(withJSONObject: $0.1)) })
            let url = root.appendingPathComponent("\(index).zip")
            try archive.data.write(to: url)
            return url
        }
        let source = ResourceRecipes(archives: urls, paths: [])
        let loot = try XCTUnwrap(source.loot(for: "example:test", entity: true))
        XCTAssertEqual(loot.drops.map(\.identifier), ["minecraft:apple", "minecraft:diamond", "minecraft:stick"])
        XCTAssertTrue(loot.drops.allSatisfy { $0.conditions == ["Killed by a player"] })
        XCTAssertTrue(loot.unresolved.isEmpty)
        XCTAssertEqual(try source.drops(for: "example:test", entity: true), ["minecraft:apple", "minecraft:diamond", "minecraft:stick"])
        let missing = try XCTUnwrap(source.loot(for: "example:missing", entity: true))
        XCTAssertFalse(missing.found)
        XCTAssertTrue(missing.drops.isEmpty)
    }

    func testReferencedWalkIsCancellableAndRejectsMalformedOrUnboundedGraphs() throws {
        let chain = table([["type": "minecraft:loot_table", "value": "example:next"]])
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                chain, tables: { _ in self.table([["type": "minecraft:loot_table", "value": "example:\(checks)"]]) },
                check: {
                    checks += 1
                    if checks == 7 { throw Stop.requested }
                })
        ) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(checks, 7)
        var level = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                chain,
                tables: { _ in
                    level += 1
                    return self.table([["type": "minecraft:loot_table", "value": "example:\(level)"]])
                })
        ) { XCTAssertTrue($0.localizedDescription.contains("32 levels")) }
        XCTAssertThrowsError(try ResourceRecipes.loot(chain, tables: { _ in ["pools": "broken"] }))
        XCTAssertThrowsError(try ResourceRecipes.loot(table([["type": "minecraft:tag", "name": "example:broken"]]), tags: { _ in ["values": [12]] }))
    }

    func testArchiveReferenceAndByteBudgetsAreGlobalAndFailuresDoNotPopulateTheCache() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let counts: [(String, Int, [String: Any], String)] = [
            ("many", 256, ["pools": []], "256 resources"),
            ("bytes", 12, ["pools": [], "foreign": String(repeating: "x", count: 800_000)], "8 MiB"),
        ]
        for (name, count, child, message) in counts {
            let value = table(Array(repeating: ["type": "minecraft:loot_table", "value": "example:child"], count: count))
            let archive = try TestResources.archive([
                ("data/example/loot_table/entities/test.json", JSONSerialization.data(withJSONObject: value)),
                ("data/example/loot_table/child.json", JSONSerialization.data(withJSONObject: child)),
            ])
            let url = root.appendingPathComponent(name + ".zip")
            try archive.data.write(to: url)
            let source = ResourceRecipes(archives: [url], paths: [])
            XCTAssertThrowsError(try source.loot(for: "example:test", entity: true)) { XCTAssertTrue($0.localizedDescription.contains(message)) }
            let replacement = try TestResources.archive([("data/example/loot_table/entities/test.json", Data(#"{"pools":[]}"#.utf8))])
            try replacement.data.write(to: url)
            let empty = try XCTUnwrap(source.loot(for: "example:test", entity: true))
            XCTAssertTrue(empty.found)
            XCTAssertTrue(empty.drops.isEmpty)
            XCTAssertTrue(empty.unresolved.isEmpty)
        }
    }

    func testAllOneHundredJava1211EntityTablesResolveTheirReferencesAndKnownItems() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let archive = try ZipArchive(url: jar)
        let source = ResourceRecipes(archives: [jar], paths: [])
        let prefix = "data/minecraft/loot_table/entities/"
        let paths = archive.entries.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted()
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        XCTAssertEqual(paths.count, 100)
        for path in paths {
            let identifier = "minecraft:" + path.dropFirst(prefix.count).dropLast(5)
            let loot = try XCTUnwrap(source.loot(for: identifier, entity: true))
            XCTAssertTrue(loot.found, path)
            XCTAssertTrue(loot.unresolved.isEmpty, "\(path): \(loot.unresolved)")
            for drop in loot.drops { XCTAssertNotNil(library.manifest.record(.init(resourceID: drop.identifier, kind: .item)), drop.identifier) }
        }
        let creeper = try XCTUnwrap(source.loot(for: "minecraft:creeper", entity: true))
        XCTAssertEqual(creeper.drops.count, 13)
        XCTAssertEqual(creeper.drops.first?.identifier, "minecraft:gunpowder")
        let discs = creeper.drops.filter { $0.identifier.hasPrefix("minecraft:music_disc_") }
        XCTAssertEqual(discs.count, 12)
        XCTAssertTrue(discs.allSatisfy { $0.conditions == ["Killer: Skeletons"] })
        for id in ["guardian", "elder_guardian"] {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + id, entity: true))
            XCTAssertTrue(
                Set(["minecraft:cod", "minecraft:salmon", "minecraft:tropical_fish", "minecraft:pufferfish"]).isSubset(of: Set(loot.drops.map(\.identifier))))
        }
        let sheep = try XCTUnwrap(source.loot(for: "minecraft:sheep/black", entity: true))
        XCTAssertEqual(Set(sheep.drops.map(\.identifier)), ["minecraft:black_wool", "minecraft:mutton", "minecraft:cooked_mutton"])
        for (entity, raw) in [
            ("cow", "beef"), ("pig", "porkchop"), ("chicken", "chicken"), ("rabbit", "rabbit"), ("cod", "cod"), ("salmon", "salmon"), ("sheep", "mutton"),
        ] {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + entity, entity: true))
            let uncooked = try XCTUnwrap(loot.drops.first { $0.identifier == "minecraft:" + raw })
            let cooked = try XCTUnwrap(loot.drops.first { $0.identifier == "minecraft:cooked_" + raw })
            XCTAssertTrue(uncooked.conditions.contains { $0.hasPrefix("Not: (Entity is on fire or Direct attacker main hand enchantment: Smelts Loot)") })
            XCTAssertTrue(cooked.conditions.contains { $0 == "(Entity is on fire or Direct attacker main hand enchantment: Smelts Loot)" })
        }
        print("NATIVE_LOOT_REFERENCES tables=\(paths.count) creeper=\(creeper.drops.count) discs=\(discs.count)")
    }

    private func table(_ entries: [[String: Any]]) -> [String: Any] { ["pools": [["entries": entries]]] }
}
