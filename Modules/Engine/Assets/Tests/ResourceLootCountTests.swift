import Assets
import Formats
import Foundation
import Minecraft
import TestSupport
import XCTest

final class ResourceLootCountTests: XCTestCase {
    private enum Stop: Error { case requested }

    func testDefaultRoundedUniformAndBinomialCountsMatchNativeProviders() throws {
        XCTAssertEqual(try result([]).drops.first?.amount.range, 1...1)
        let cases: [(Any, ClosedRange<Int>)] = [
            (2.5, 3...3), (2.49999999, 3...3),
            (["type": "minecraft:constant", "value": 4.2], 4...4),
            (uniform(0.2, 2.8), 0...3), (uniform(5, 2), 5...5),
            (["type": "minecraft:binomial", "n": 4, "p": 0.5], 0...4),
            (["type": "minecraft:binomial", "n": 4, "p": 1], 4...4),
            (["type": "minecraft:binomial", "n": 4, "p": uniform(1, 0)], 4...4),
            (["type": "minecraft:binomial", "n": 4, "p": uniform(-Double(Int32.max), Double(Int32.max))], 0...4),
            (uniform(-6, 2), 0...2),
        ]
        for (count, expected) in cases {
            XCTAssertEqual(try result([set(count)]).drops.first?.amount.range, expected, "\(count)")
        }
        let emptyCounts: [Any] = [-0.5, ["type": "minecraft:binomial", "n": 4, "p": 0]]
        for count in emptyCounts {
            XCTAssertTrue(try result([set(count)]).drops.isEmpty)
        }
        XCTAssertEqual(try result([set(-6), set(2, add: true)]).drops.first?.amount.range, 2...2)
    }

    func testFunctionsKeepTheirLeafPoolTableAndReferenceOrderWithoutMultiplyingItemCountsByRolls() throws {
        let child: [String: Any] = [
            "functions": [set(2, add: true)],
            "pools": [["rolls": 2, "functions": [set(1, add: true)], "entries": [["type": "minecraft:item", "name": "example:item", "functions": [set(2)]]]]],
        ]
        let root: [String: Any] = [
            "functions": [set(5, add: true)],
            "pools": [
                [
                    "rolls": uniform(1, 3), "functions": [set(4, add: true)],
                    "entries": [["type": "minecraft:loot_table", "value": "example:child", "functions": [set(3, add: true)]]],
                ]
            ],
        ]
        let drop = try XCTUnwrap(ResourceRecipes.loot(root, tables: { _ in child }).drops.first)
        XCTAssertEqual(drop.amount.range, 17...17)
        XCTAssertEqual(drop.rolls.map(\.range), [1...3, 2...2])
        let noRolls: [String: Any] = ["pools": [["rolls": 0, "entries": [["type": "minecraft:item", "name": "example:item"]]]]]
        XCTAssertTrue(try ResourceRecipes.loot(noRolls).drops.isEmpty)
        let luck: [String: Any] = ["pools": [["rolls": 0, "bonus_rolls": 1, "entries": [["type": "minecraft:item", "name": "example:item"]]]]]
        let lucky = try XCTUnwrap(ResourceRecipes.loot(luck).drops.first)
        XCTAssertEqual(lucky.rolls.first?.details, ["Affected by Luck"])
    }

    func testConditionalCountsKeepBothAmountsAndSharedReferencesKeepDistinctRolls() throws {
        var effect = set(2)
        effect["conditions"] = [["condition": "minecraft:killed_by_player"]]
        let conditional = try result([effect])
        XCTAssertEqual(conditional.drops.map(\.amount.range), [1...1, 2...2])
        XCTAssertEqual(conditional.drops.map(\.conditions), [["Not: Killed by a player"], ["Killed by a player"]])
        let child = table([])
        let root: [String: Any] = [
            "pools": [1, 2].map { value -> [String: Any] in ["rolls": value, "entries": [["type": "minecraft:loot_table", "value": "example:shared"]]] }
        ]
        let drops = try ResourceRecipes.loot(root, tables: { _ in child }).drops
        XCTAssertEqual(drops.count, 2)
        XCTAssertTrue(drops[0].rolls.isEmpty)
        XCTAssertEqual(drops[1].rolls.map(\.range), [2...2])
    }

    func testBonusBaseRangesLimitsAndLaterSetCountPreserveTheirOrder() throws {
        let bonus: [String: Any] = [
            "function": "minecraft:apply_bonus", "enchantment": "minecraft:fortune", "formula": "minecraft:binomial_with_bonus_count",
            "parameters": ["extra": 3, "probability": 0.5],
        ]
        let increased = try XCTUnwrap(result([bonus]).drops.first)
        XCTAssertEqual(increased.amount.range, 1...4)
        XCTAssertEqual(increased.amount.details, ["Fortune I: +0–1; II: +0–2; III: +0–3"])
        let limit: [String: Any] = ["function": "minecraft:limit_count", "limit": ["min": 2, "max": 3]]
        let limited = try XCTUnwrap(result([bonus, limit]).drops.first)
        XCTAssertEqual(limited.amount.range, 2...3)
        XCTAssertEqual(limited.amount.details, ["Fortune I: +0–1; II: +0–2; III: +0–3", "Count limit: 2…3"])
        let reset = try XCTUnwrap(result([bonus, limit, set(7)]).drops.first)
        XCTAssertEqual(reset.amount.range, 7...7)
        XCTAssertTrue(reset.amount.details.isEmpty)
        XCTAssertTrue(try result([bonus, ["function": "minecraft:limit_count", "limit": ["max": 0]]]).drops.isEmpty)
        XCTAssertNil(try result([["function": "minecraft:limit_count", "limit": ["min": 5, "max": 2]]]).drops.first?.amount.range)
        let mushroom = try XCTUnwrap(result([set(uniform(-6, 2)), ["function": "minecraft:limit_count", "limit": ["min": 0]]]).drops.first)
        XCTAssertEqual(mushroom.amount.range, 0...2)
    }

    func testEmptySmeltingKeepsTheOriginalItemWhenALaterCountRevivesIt() throws {
        let smelt: [String: Any] = ["function": "minecraft:furnace_smelt"]
        var reads = 0
        let empty = try ResourceRecipes.loot(
            table([set(0), smelt, set(2)]),
            smelting: { _ in
                reads += 1
                return ["example:cooked"]
            })
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(empty.drops.map(\.identifier), ["example:item"])
        XCTAssertEqual(empty.drops.first?.amount.range, 2...2)
        let mixed = try ResourceRecipes.loot(table([set(uniform(0, 1)), smelt, set(1, add: true)]), smelting: { _ in ["example:cooked"] })
        XCTAssertEqual(mixed.drops.map(\.identifier), ["example:item", "example:cooked"])
        XCTAssertEqual(mixed.drops.map(\.amount.range), [1...1, 2...2])
    }

    func testUnknownOverflowMalformedCancellationAndProviderBudgetsStayExplicit() throws {
        let score: [String: Any] = ["type": "minecraft:score", "target": "this", "score": "amount"]
        let unknown = try XCTUnwrap(result([set(score)]).drops.first)
        XCTAssertNil(unknown.amount.range)
        XCTAssertEqual(unknown.amount.text, "Unknown")
        XCTAssertEqual(try result([set(score), set(4)]).drops.first?.amount.range, 4...4)
        XCTAssertNil(try result([set(Int32.max), set(1, add: true)]).drops.first?.amount.range)
        let bounded = try XCTUnwrap(result([set(score), ["function": "minecraft:limit_count", "limit": ["min": 2, "max": 5]]]).drops.first)
        XCTAssertEqual(bounded.amount.range, 2...5)
        let missingRolls = try ResourceRecipes.loot(["pools": [["entries": [["type": "minecraft:item", "name": "example:item"]]]]])
        XCTAssertNil(missingRolls.drops.first?.rolls.first?.range)
        let malformedCounts: [Any] = [true, "bad", ["type": "minecraft:uniform", "min": 0], Double.infinity, uniform(0, Int(Int32.max))]
        for count in malformedCounts {
            XCTAssertThrowsError(try result([set(count)]))
        }
        var deep: Any = 1
        for _ in 0..<16 { deep = ["type": "minecraft:uniform", "min": deep, "max": 2] }
        XCTAssertThrowsError(try result([set(deep)]))
        var wide: Any = 1
        for _ in 0..<9 { wide = ["type": "minecraft:uniform", "min": wide, "max": wide] }
        XCTAssertThrowsError(try result([set(wide)]))
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                table([set(wide)]),
                check: {
                    checks += 1
                    if checks > 12 { throw Stop.requested }
                })
        ) { XCTAssertTrue($0 is Stop) }
        let many: [String: Any] = [
            "functions": Array(repeating: set(1), count: 64),
            "pools": [["rolls": 1, "entries": Array(repeating: ["type": "minecraft:item", "name": "example:item"], count: 256)]],
        ]
        XCTAssertThrowsError(try ResourceRecipes.loot(many)) { XCTAssertTrue($0.localizedDescription.contains("16384")) }
        let longContext: [String: Any] = [
            "function": "minecraft:apply_bonus", "formula": "minecraft:ore_drops", "enchantment": "example:" + String(repeating: "x", count: 256),
        ]
        XCTAssertThrowsError(try result([longContext])) { XCTAssertTrue($0.localizedDescription.contains("256 bytes")) }
        let repeated: [String: Any] = [
            "functions": Array(repeating: ["function": "minecraft:limit_count", "limit": [:]] as [String: Any], count: 64),
            "pools": [["rolls": 1, "entries": Array(repeating: ["type": "minecraft:item", "name": "example:item"], count: 256)]],
        ]
        XCTAssertThrowsError(try ResourceRecipes.loot(repeated)) { XCTAssertTrue($0.localizedDescription.contains("16384")) }
    }

    func testAllNativeEntityAndBlockTablesHaveKnownBaseAmountsAndExpectedRepresentativeRanges() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let archive = try ZipArchive(url: jar)
        func object(_ path: String) throws -> [String: Any]? {
            guard let data = try archive.read(path, limit: 1 << 20) else { return nil }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let paths = archive.entries.keys.filter {
            ($0.hasPrefix("data/minecraft/loot_table/entities/") || $0.hasPrefix("data/minecraft/loot_table/blocks/")) && $0.hasSuffix(".json")
        }.sorted()
        XCTAssertEqual(paths.count, 1082)
        var total = 0
        for path in paths {
            let loot = try ResourceRecipes.loot(
                XCTUnwrap(object(path)), tables: { try object("data/minecraft/loot_table/" + ResourceIdentifier($0).path + ".json") },
                tags: { try object("data/minecraft/tags/item/" + ResourceIdentifier($0).path + ".json") }, smelting: { _ in [] })
            for drop in loot.drops {
                XCTAssertFalse(drop.conditions.contains { $0.contains("Earlier alternatives") || $0.contains("Earlier sequence") }, path)
                XCTAssertFalse(
                    drop.conditions.contains { $0.contains("Chance depends on") || $0.contains("chance: Unknown") || $0.contains("; I: Unknown") }, path)
                XCTAssertNotNil(drop.amount.range, "\(path): \(drop.identifier)")
                XCTAssertTrue(drop.rolls.allSatisfy { $0.range != nil }, path)
                XCTAssertFalse(drop.amount.adjustments.contains(.context("Fortune")), path)
                XCTAssertFalse(drop.amount.adjustments.contains(.context("Looting")), path)
            }
            total += loot.drops.count
        }
        XCTAssertGreaterThan(total, 1000)
        let source = ResourceRecipes(archives: [jar], paths: [])
        let examples: [(String, String, ClosedRange<Int>)] = [
            ("blocks/wheat", "minecraft:wheat_seeds", 1...4), ("blocks/melon", "minecraft:melon_slice", 3...7),
            ("blocks/brown_mushroom_block", "minecraft:brown_mushroom", 0...2), ("entities/iron_golem", "minecraft:iron_ingot", 3...5),
            ("entities/chicken", "minecraft:feather", 0...2),
        ]
        for (target, item, amount) in examples {
            let entity = target.hasPrefix("entities/")
            let id = "minecraft:" + target.dropFirst(entity ? 9 : 7)
            let loot = try XCTUnwrap(source.loot(for: id, entity: entity))
            XCTAssertTrue(loot.drops.contains { $0.identifier == item && $0.amount.range == amount }, target)
        }
        let witch = try XCTUnwrap(source.loot(for: "minecraft:witch", entity: true))
        XCTAssertTrue(witch.drops.contains { $0.rolls.map(\.range) == [1...3] })
        for name in ["looting", "fortune"] {
            XCTAssertEqual(try object("data/minecraft/enchantment/" + name + ".json")?["max_level"] as? Int, 3)
        }
    }

    private func uniform(_ minimum: Any, _ maximum: Any) -> [String: Any] {
        ["type": "minecraft:uniform", "min": minimum, "max": maximum]
    }

    private func set(_ count: Any, add: Bool = false) -> [String: Any] {
        ["function": "minecraft:set_count", "count": count, "add": add]
    }

    private func table(_ effects: [[String: Any]]) -> [String: Any] {
        ["pools": [["rolls": 1, "entries": [["type": "minecraft:item", "name": "example:item", "functions": effects]]]]]
    }

    private func result(_ effects: [[String: Any]]) throws -> ResourceRecipes.Loot { try ResourceRecipes.loot(table(effects)) }
}
