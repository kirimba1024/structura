import Assets
import Formats
import Foundation
import Synchronization
import TestSupport
import XCTest

final class ResourceLootFunctionTests: XCTestCase {
    private enum Stop: Error { case requested }
    private let smelt: [String: Any] = ["function": "minecraft:furnace_smelt"]

    func testSmeltingSeparatesRawAndCookedWithInheritedAndNegatedConditions() throws {
        let effect: [String: Any] = [
            "function": "minecraft:furnace_smelt",
            "conditions": [["condition": "minecraft:entity_properties", "entity": "this", "predicate": ["flags": ["is_on_fire": true]]]],
        ]
        let root: [String: Any] = [
            "pools": [
                [
                    "conditions": [["condition": "minecraft:killed_by_player"]],
                    "entries": [
                        ["type": "minecraft:item", "name": "minecraft:beef", "functions": [effect, ["function": "minecraft:set_count", "count": 2]]]
                    ],
                ]
            ]
        ]
        let loot = try ResourceRecipes.loot(root, smelting: { _ in ["minecraft:cooked_beef"] })
        XCTAssertTrue(loot.unresolved.isEmpty)
        XCTAssertEqual(loot.drops.map(\.identifier), ["minecraft:beef", "minecraft:cooked_beef"])
        XCTAssertEqual(loot.drops[0].conditions, ["Killed by a player", "Not: Entity is on fire"])
        XCTAssertEqual(loot.drops[1].conditions, ["Killed by a player", "Entity is on fire"])
    }

    func testFunctionsRunFromTheLeafThroughReferencedPoolsTablesAndTheOuterEntry() throws {
        let child: [String: Any] = [
            "functions": [smelt],
            "pools": [["functions": [smelt], "entries": [["type": "minecraft:item", "name": "example:raw", "functions": [smelt]]]]],
        ]
        let root: [String: Any] = [
            "functions": [smelt],
            "pools": [["functions": [smelt], "entries": [["type": "minecraft:loot_table", "value": "example:child", "functions": [smelt]]]]],
        ]
        var inputs: [String] = []
        let names = ["raw", "leaf", "inner_pool", "inner_table", "reference", "outer_pool", "outer_table"].map { "example:" + $0 }
        let mapping = Dictionary(uniqueKeysWithValues: zip(names, names.dropFirst()))
        let loot = try ResourceRecipes.loot(
            root, tables: { _ in child },
            smelting: { id in
                inputs.append(id)
                return mapping[id].map { [$0] } ?? []
            })
        XCTAssertEqual(inputs, Array(names.dropLast()))
        XCTAssertEqual(loot.drops.map(\.identifier), ["example:outer_table"])
        let tag = try ResourceRecipes.loot(
            table(["type": "minecraft:tag", "name": "example:food", "functions": [smelt]]), tags: { _ in ["values": ["example:raw"]] },
            smelting: { _ in ["example:cooked"] })
        XCTAssertEqual(tag.drops.map(\.identifier), ["example:cooked"])
    }

    func testNoRecipeMissingResolverAndUnsupportedFunctionsStayDifferent() throws {
        let root = table(["type": "minecraft:item", "name": "example:raw", "functions": [smelt]])
        let unchanged = try ResourceRecipes.loot(root, smelting: { _ in [] })
        XCTAssertEqual(unchanged.drops.map(\.identifier), ["example:raw"])
        XCTAssertTrue(unchanged.unresolved.isEmpty)
        let unknown = try ResourceRecipes.loot(root)
        XCTAssertTrue(unknown.drops.isEmpty)
        XCTAssertEqual(unknown.unresolved, ["minecraft:furnace_smelt · example:raw"])
        let effect: [String: Any] = ["function": "example:transform", "conditions": [["condition": "minecraft:killed_by_player"]]]
        let partial = try ResourceRecipes.loot(table(["type": "minecraft:item", "name": "example:raw", "functions": [effect]]))
        XCTAssertEqual(partial.drops.map(\.identifier), ["example:raw"])
        XCTAssertEqual(partial.drops[0].conditions, ["Not: Killed by a player"])
        XCTAssertEqual(partial.unresolved, ["example:transform · example:raw"])
    }

    func testMalformedAndExpandingFunctionsFailWithinCancellationBounds() throws {
        let root = table(["type": "minecraft:item", "name": "example:raw", "functions": [smelt, smelt]])
        var calls = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                root,
                smelting: { _ in
                    calls += 1
                    return (0..<2049).map { "example:item_\($0)" }
                })
        ) { XCTAssertTrue($0.localizedDescription.contains("4096 possible outcomes")) }
        XCTAssertEqual(calls, 3)
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                root, smelting: { _ in (0..<32).map { "example:item_\($0)" } },
                check: {
                    checks += 1
                    if checks > 12 { throw Stop.requested }
                })
        ) { XCTAssertTrue($0 is Stop) }
        XCTAssertThrowsError(try ResourceRecipes.loot(["functions": "broken", "pools": []]))
        XCTAssertThrowsError(
            try ResourceRecipes.loot(table(["type": "minecraft:item", "name": "example:raw", "functions": Array(repeating: smelt, count: 65)])))
    }

    func testSelectedArchiveSmeltingUsesTaggedIngredientsOverridesAndOnlyFurnaceRecipes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files: [[(String, [String: Any])]] = [
            [
                ("data/example/loot_table/entities/test.json", table(["type": "minecraft:item", "name": "example:raw", "functions": [smelt]])),
                ("data/example/recipes/unrelated_name.json", recipe("minecraft:smelting", ingredient: ["tag": "example:food"], result: "example:old")),
                ("data/example/tags/item/food.json", ["values": ["#example:nested"]]),
                ("data/example/tags/item/nested.json", ["values": ["example:raw"]]),
                ("data/example/recipe/smoked.json", recipe("minecraft:smoking", ingredient: ["item": "example:raw"], result: "example:wrong")),
            ],
            [("data/example/recipes/unrelated_name.json", recipe("minecraft:smelting", ingredient: ["tag": "example:food"], result: "example:cooked"))],
        ]
        let urls = try files.enumerated().map { index, files in
            let url = root.appendingPathComponent("\(index).zip")
            try TestResources.archive(files.map { ($0.0, try JSONSerialization.data(withJSONObject: $0.1)) }).data.write(to: url)
            return url
        }
        let source = ResourceRecipes(archives: urls, paths: [])
        for _ in 0..<2 {
            let loot = try XCTUnwrap(source.loot(for: "example:test", entity: true))
            XCTAssertEqual(loot.drops.map(\.identifier), ["example:cooked"])
            XCTAssertTrue(loot.unresolved.isEmpty)
        }
    }

    func testCancelledAndBrokenRecipeIndexesAreNotCached() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("source.zip")
        let entry = (
            "data/example/loot_table/entities/test.json",
            try JSONSerialization.data(withJSONObject: table(["type": "minecraft:item", "name": "example:raw", "functions": [smelt]]))
        )
        try TestResources.archive([entry, ("data/example/recipe/broken.json", Data("{".utf8))]).data.write(to: url)
        let source = ResourceRecipes(archives: [url], paths: [])
        XCTAssertThrowsError(try source.loot(for: "example:test", entity: true))
        let recipes = try (0..<32).map { index in
            (
                "data/example/recipe/\(index).json",
                try JSONSerialization.data(withJSONObject: recipe("minecraft:smelting", ingredient: ["item": "example:raw"], result: "example:cooked"))
            )
        }
        try TestResources.archive([entry] + recipes).data.write(to: url)
        let calls = Mutex(0)
        XCTAssertThrowsError(
            try source.loot(
                for: "example:test", entity: true,
                check: {
                    if calls.withLock({
                        $0 += 1
                        return $0 > 20
                    }) {
                        throw Stop.requested
                    }
                })
        ) { XCTAssertTrue($0 is Stop) }
        let ready = try XCTUnwrap(source.loot(for: "example:test", entity: true))
        XCTAssertEqual(ready.drops.map(\.identifier), ["example:cooked"])
        XCTAssertTrue(ready.unresolved.isEmpty)
    }

    func testSmeltingIndexStopsAtItsIdentifierBudgetBeforeReadingLaterResources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = table(["type": "minecraft:item", "name": "example:raw_0", "functions": [smelt]])
        var files = [
            ("data/example/loot_table/entities/test.json", try JSONSerialization.data(withJSONObject: entry)),
            ("data/example/tags/item/food.json", try JSONSerialization.data(withJSONObject: ["values": (0..<512).map { "example:raw_\($0)" }])),
        ]
        for index in 0..<20 {
            let value = recipe("minecraft:smelting", ingredient: ["tag": "example:food"], result: "example:" + String(repeating: "x", count: 96) + "_\(index)")
            files.append(("data/example/recipe/\(index).json", try JSONSerialization.data(withJSONObject: value)))
        }
        files.append(("data/example/recipe/zz_broken.json", Data("{".utf8)))
        let url = root.appendingPathComponent("bounded.zip")
        try TestResources.archive(files).data.write(to: url)
        let source = ResourceRecipes(archives: [url], paths: [])
        XCTAssertThrowsError(try source.loot(for: "example:test", entity: true)) { XCTAssertTrue($0.localizedDescription.contains("256 KiB")) }
    }

    private func table(_ entry: [String: Any]) -> [String: Any] { ["pools": [["entries": [entry]]]] }
    private func recipe(_ type: String, ingredient: [String: String], result: String) -> [String: Any] {
        ["type": type, "ingredient": ingredient, "result": ["id": result]]
    }
}
