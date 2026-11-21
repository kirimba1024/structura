import Assets
import Formats
import Foundation
import TestSupport
import XCTest

final class ResourceLootItemDataTests: XCTestCase {
    private enum Stop: Error { case requested }

    func testPotionVariantsKeepTheirOwnRulesAndConditionalDataDoesNotBecomeADropCondition() throws {
        var conditional = potion("minecraft:poison")
        conditional["conditions"] = [["condition": "minecraft:killed_by_player"]]
        let loot = try ResourceRecipes.loot([
            "pools": [["entries": [entry([potion("minecraft:slowness")]), entry([conditional]), entry([])]]]
        ])
        XCTAssertEqual(loot.drops.count, 3)
        XCTAssertTrue(loot.drops.allSatisfy { $0.identifier == "minecraft:tipped_arrow" && $0.conditions.isEmpty && $0.amount.range == 1...1 })
        XCTAssertEqual(loot.drops.map(\.itemDataRules), [["Set potion: Slowness"], ["If Killed by a player: Set potion: Poison"], []])
        let impossible = potion("minecraft:poison").merging(["conditions": [["condition": "minecraft:random_chance", "chance": 0]]]) { _, new in new }
        XCTAssertEqual(try result([impossible]).drops.first?.itemDataRules, [])
        XCTAssertEqual(try result([potion("example:CustomPotion")]).drops.first?.itemDataRules, ["Set potion: example:CustomPotion"])
    }

    func testBottleLevelsUseNativeIntegerProvidersThenClampTheAmplifier() throws {
        let cases: [(Any, String)] = [
            (-12, "I"), (0.49, "I"), (0.5, "II"), (3, "IV"), (20, "V"),
            (["type": "minecraft:uniform", "min": 0, "max": 4], "I–V"),
            (["type": "minecraft:uniform", "min": 3, "max": 1], "IV"),
            (["type": "minecraft:constant", "value": 2], "III"),
            (["type": "minecraft:binomial", "n": 3, "p": 0.5], "I–IV"),
            (["type": "example:context"], "Unknown"),
        ]
        for (provider, expected) in cases {
            let loot = try result([["function": "minecraft:set_ominous_bottle_amplifier", "amplifier": provider]])
            XCTAssertEqual(loot.drops.first?.itemDataRules, ["Set ominous bottle level: " + expected])
            XCTAssertEqual(loot.drops.first?.amount.range, 1...1)
        }
    }

    func testComponentFiltersAndMatchingBlockStateRemainSourceDependentAndUnknownNamesStayExact() throws {
        let copy: [String: Any] = [
            "function": "minecraft:copy_components", "source": "block_entity",
            "include": ["minecraft:custom_name", "minecraft:container", "example:CustomData"], "exclude": ["minecraft:container"],
        ]
        let state: [String: Any] = ["function": "minecraft:copy_state", "block": "minecraft:beehive", "properties": ["honey_level"]]
        XCTAssertEqual(
            try result([copy, state]).drops.first?.itemDataRules,
            ["Copy from block entity when present: custom name, example:CustomData", "Copy matching block state: honey level (Beehive)"])
        let all: [String: Any] = ["function": "minecraft:copy_components", "source": "block_entity", "exclude": ["minecraft:bees"]]
        XCTAssertEqual(try result([all]).drops.first?.itemDataRules, ["Copy from block entity when present: all available item data. Exclude: bees"])
        let none = copy.merging(["include": [String]()]) { _, new in new }
        XCTAssertEqual(try result([none]).drops.first?.itemDataRules, ["Copy from block entity when present: no item data"])
        let unknown = copy.merging(["source": "example:source"]) { _, new in new }
        XCTAssertEqual(
            try result([unknown]).drops.first?.itemDataRules, ["Copy from unknown source (example:source) when present: custom name, example:CustomData"])
        let unsupported = try result([["function": "minecraft:set_components", "components": ["example:data": 9]]])
        XCTAssertEqual(unsupported.drops.first?.itemDataRules, ["Unknown item data change: minecraft:set_components"])
        XCTAssertFalse(unsupported.drops.isEmpty)
    }

    func testRulesKeepLeafPoolTableAndReferenceOrderAcrossCountBranchesAndSmelting() throws {
        let child: [String: Any] = [
            "functions": [potion("minecraft:long_slowness")],
            "pools": [["functions": [potion("minecraft:poison")], "entries": [entry([potion("minecraft:slowness")])]]],
        ]
        let root: [String: Any] = [
            "functions": [potion("minecraft:strong_slowness")],
            "pools": [["entries": [["type": "minecraft:loot_table", "value": "example:child", "functions": [potion("minecraft:long_poison")]]]]],
        ]
        let referenced = try ResourceRecipes.loot(root, tables: { _ in child })
        XCTAssertEqual(
            referenced.drops.first?.itemDataRules,
            [
                "Set potion: Slowness", "Set potion: Poison", "Set potion: Long Slowness", "Set potion: Long Poison", "Set potion: Strong Slowness",
            ])
        let count: [String: Any] = [
            "function": "minecraft:set_count", "count": 2, "conditions": [["condition": "minecraft:killed_by_player"]],
        ]
        let smelt: [String: Any] = ["function": "minecraft:furnace_smelt", "conditions": [["condition": "minecraft:killed_by_player"]]]
        let transformed = try ResourceRecipes.loot(
            table([potion("minecraft:slowness"), count, smelt, potion("minecraft:poison")]), smelting: { _ in ["example:cooked"] })
        XCTAssertTrue(transformed.drops.contains { $0.identifier == "example:cooked" && $0.amount.range == 2...2 })
        for drop in transformed.drops {
            let expected =
                drop.identifier == "example:cooked"
                ? ["Set potion: Slowness", "Smelting replaces prior item data with recipe result data.", "Set potion: Poison"]
                : ["Set potion: Slowness", "Set potion: Poison"]
            XCTAssertEqual(drop.itemDataRules, expected)
        }
        let revived = try ResourceRecipes.loot(
            table([potion("minecraft:slowness"), ["function": "minecraft:set_count", "count": 0], smelt, ["function": "minecraft:set_count", "count": 1]]),
            smelting: { _ in
                XCTFail("An empty stack must not be smelted")
                return []
            })
        XCTAssertEqual(revived.drops.first?.itemDataRules, ["Set potion: Slowness"])
        let noRecipe = try ResourceRecipes.loot(table([potion("minecraft:slowness"), smelt]), smelting: { _ in [] })
        XCTAssertEqual(noRecipe.drops.first?.itemDataRules, ["Set potion: Slowness"])
        let sameID = try ResourceRecipes.loot(table([potion("minecraft:slowness"), smelt]), smelting: { [$0] })
        XCTAssertEqual(
            sameID.drops.map(\.itemDataRules),
            [
                ["Set potion: Slowness"], ["Set potion: Slowness", "Smelting replaces prior item data with recipe result data."],
            ])
    }

    func testMalformedRulesCancellationAndSharedTextBudgetsStayVisibleFailures() throws {
        let invalid: [[String: Any]] = [
            ["function": "minecraft:set_potion"], ["function": "minecraft:set_potion", "id": true], ["function": "minecraft:set_potion", "id": "minecraft:"],
            ["function": "minecraft:set_potion", "id": String(repeating: "a", count: 257)],
            ["function": "minecraft:set_ominous_bottle_amplifier"], ["function": "minecraft:set_ominous_bottle_amplifier", "amplifier": true],
            ["function": "minecraft:set_ominous_bottle_amplifier", "amplifier": Double.infinity],
            ["function": "minecraft:copy_components", "source": "block_entity", "include": [1]],
            ["function": "minecraft:copy_components", "source": "block_entity", "include": Array(repeating: "minecraft:bees", count: 65)],
            ["function": "minecraft:copy_state", "block": "minecraft:beehive"],
            ["function": "minecraft:copy_state", "block": "minecraft:beehive", "properties": [false]],
        ]
        for effect in invalid { XCTAssertThrowsError(try result([effect]), "\(effect)") }
        let longRule: [String: Any] = [
            "function": "minecraft:copy_components", "source": "block_entity",
            "include": (0..<64).map { "example:" + String(repeating: "a", count: 244) + "\($0)" },
        ]
        XCTAssertThrowsError(try result([longRule, longRule])) { XCTAssertTrue($0.localizedDescription.contains("16384")) }
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                table([longRule]),
                check: {
                    checks += 1
                    if checks > 16 { throw Stop.requested }
                })
        ) { XCTAssertTrue($0 is Stop) }
        let growing = table([["function": "minecraft:furnace_smelt"]] + Array(repeating: potion("minecraft:slowness"), count: 8))
        XCTAssertThrowsError(try ResourceRecipes.loot(growing, smelting: { _ in (0..<4000).map { "example:item_\($0)" } })) {
            XCTAssertTrue($0.localizedDescription.contains("16384 work steps"))
        }
    }

    func testEveryNativeBlockAndEntityItemDataFunctionHasAnExplicitRule() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let archive = try ZipArchive(url: jar)
        let source = ResourceRecipes(archives: [jar], paths: [])
        let functions: Set<String> = ["minecraft:copy_components", "minecraft:copy_state", "minecraft:set_potion", "minecraft:set_ominous_bottle_amplifier"]
        var counts: [String: Int] = [:]
        let paths = archive.entries.keys.filter {
            ($0.hasPrefix("data/minecraft/loot_table/blocks/") || $0.hasPrefix("data/minecraft/loot_table/entities/")) && $0.hasSuffix(".json")
        }.sorted()
        XCTAssertEqual(paths.count, 1082)
        var affected = 0
        for path in paths {
            let bytes = try XCTUnwrap(archive.read(path))
            let root = try JSONSerialization.jsonObject(with: bytes)
            var local = 0
            func visit(_ value: Any) {
                if let value = value as? [String: Any] {
                    if let type = value["function"] as? String, functions.contains(type) {
                        counts[type, default: 0] += 1
                        local += 1
                    }
                    for child in value.values { visit(child) }
                } else if let value = value as? [Any] {
                    for child in value { visit(child) }
                }
            }
            visit(root)
            if local == 0 { continue }
            affected += 1
            let entity = path.contains("/entities/")
            let prefix = entity ? "data/minecraft/loot_table/entities/" : "data/minecraft/loot_table/blocks/"
            let id = "minecraft:" + String(path.dropFirst(prefix.count).dropLast(5))
            let loot = try XCTUnwrap(source.loot(for: id, entity: entity))
            let expectedUnresolved = id == "minecraft:decorated_pot" ? ["minecraft:dynamic · minecraft:sherds"] : []
            XCTAssertEqual(loot.unresolved, expectedUnresolved, path)
            let rules = loot.drops.flatMap(\.itemDataRules)
            XCTAssertFalse(rules.isEmpty, path)
            XCTAssertFalse(rules.contains { $0.contains("Unknown") || $0.contains("unknown") }, path)
        }
        XCTAssertEqual(
            counts, ["minecraft:copy_components": 49, "minecraft:copy_state": 2, "minecraft:set_potion": 2, "minecraft:set_ominous_bottle_amplifier": 1])
        for (id, expected) in [("stray", "Set potion: Slowness"), ("bogged", "Set potion: Poison"), ("pillager", "Set ominous bottle level: I–V")] {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + id, entity: true))
            XCTAssertTrue(loot.drops.flatMap(\.itemDataRules).contains(expected))
        }
        let hive = try XCTUnwrap(source.loot(for: "minecraft:beehive", entity: false))
        XCTAssertEqual(
            hive.drops.map(\.itemDataRules),
            [
                ["Copy from block entity when present: bees", "Copy matching block state: honey level (Beehive)"], [],
            ])
        let shulker = try XCTUnwrap(source.loot(for: "minecraft:shulker_box", entity: false))
        XCTAssertEqual(shulker.drops.first?.itemDataRules, ["Copy from block entity when present: custom name, stored items, lock, loot table"])
        print("NATIVE_LOOT_ITEM_DATA tables=\(paths.count) affected=\(affected) functions=\(counts.values.reduce(0,+))")
    }

    private func potion(_ id: String) -> [String: Any] { ["function": "minecraft:set_potion", "id": id] }
    private func entry(_ effects: [[String: Any]]) -> [String: Any] { ["type": "minecraft:item", "name": "minecraft:tipped_arrow", "functions": effects] }
    private func table(_ effects: [[String: Any]]) -> [String: Any] { ["pools": [["rolls": 1, "entries": [entry(effects)]]]] }
    private func result(_ effects: [[String: Any]]) throws -> ResourceRecipes.Loot { try ResourceRecipes.loot(table(effects)) }
}
