import Assets
import Formats
import Foundation
import XCTest

final class ResourceLootTotalTests: XCTestCase {
    func testAddMultiplyAndLaterNegativeAdditionFollowTheNativeRuleOrder() throws {
        for base in 0...4 {
            for addition in [-4, -1, 0, 3] {
                for cap in [3, 8] {
                    let effects = [set(base), uniformBonus(2), ore(), set(addition, add: true), limit(cap)]
                    let value = try amount(effects)
                    let totals = (1...3).map { level -> String in
                        var counts: [Int] = []
                        for added in 0...(2 * level) {
                            for factor in 1...(level + 1) {
                                counts.append(min(cap, max(0, (base + added) * factor + addition)))
                            }
                        }
                        return (level == 1 ? "With Fortune I: " : level == 2 ? "II: " : "III: ")
                            + LootCount.text(counts.min()!...counts.max()!)
                    }.joined(separator: "; ")
                    XCTAssertEqual(value.resultDetails.first, totals, "base=\(base), add=\(addition), cap=\(cap)")
                    XCTAssertEqual(value.resultDetails.last, "Count limit: 0…\(cap)")
                }
            }
        }
    }

    func testConditionalCapsAndLaterLimitsDoNotMoveBeforeTheBonus() throws {
        let capped: [String: Any] = ["function": "minecraft:enchanted_count_increase", "count": 0, "limit": 1]
        let before = try amount([set(4), capped, set(2, add: true)])
        XCTAssertEqual(before.range, 6...6)
        XCTAssertEqual(before.resultDetails, ["With Looting I: 3; II: 3; III: 3", "Looting rule count cap: 1"])
        let after = try amount([set(4), set(2, add: true), capped])
        XCTAssertEqual(after.range, 6...6)
        XCTAssertEqual(after.resultDetails.first, "With Looting I: 1; II: 1; III: 1")
        let negative = try amount([set(1), looting(-0.5), set(1, add: true)])
        XCTAssertEqual(negative.resultDetails.first, "With Looting I: 2; II: 1; III: 1")
        let binomial = try amount([
            uniformBonus(1),
            [
                "function": "minecraft:apply_bonus", "enchantment": "minecraft:fortune", "formula": "minecraft:binomial_with_bonus_count",
                "parameters": ["extra": 3, "probability": 1],
            ],
        ])
        XCTAssertEqual(binomial.resultDetails.first, "With Fortune I: 5–6; II: 6–8; III: 7–10")
        let identity = try amount([set(2), uniformBonus(0)])
        XCTAssertTrue(identity.resultDetails.isEmpty)
    }

    func testUnknownOrMixedEnchantmentsDoNotBecomeCombinedNumbersAndReplacementRestartsTheCount() throws {
        let unknown: [String: Any] = ["type": "minecraft:score", "target": "this", "score": "amount"]
        let unreadable = try amount([uniformBonus(1), looting(unknown)])
        XCTAssertFalse(unreadable.resultDetails.contains { $0.hasPrefix("With ") })
        XCTAssertTrue(unreadable.resultDetails.contains("Affected by Looting"))
        let mixed = try amount([uniformBonus(1), looting(1)])
        XCTAssertFalse(mixed.resultDetails.contains { $0.hasPrefix("With ") })
        XCTAssertEqual(mixed.resultDetails, mixed.details)
        let custom = looting(1).merging(["enchantment": "example:looting"]) { _, new in new }
        XCTAssertEqual(try amount([custom]).resultDetails.first, "With example:looting I: 2; II: 3; III: 4")
        XCTAssertFalse(try amount([looting(1), custom]).resultDetails.contains { $0.hasPrefix("With ") })
        let restored = try amount([looting(unknown), set(2), uniformBonus(1)])
        XCTAssertEqual(restored.resultDetails.first, "With Fortune I: 2–3; II: 2–4; III: 2–5")
        let overflow = try amount([set(Int32.max), ore()])
        XCTAssertEqual(overflow.resultDetails.first, "With Fortune I: Unknown; II: Unknown; III: Unknown")
        let clamped = try amount([set(Int32.max), ore(), limit(4)])
        XCTAssertEqual(clamped.resultDetails.first, "With Fortune I: 0–4; II: 0–4; III: 0–4")
    }

    func testConditionalBranchesReferencesSmeltingAndExplosionKeepTheirOwnTotals() throws {
        var bonus = looting(1)
        bonus["conditions"] = [["condition": "minecraft:killed_by_player"]]
        let branched = try ResourceRecipes.loot(table([bonus]))
        XCTAssertEqual(branched.drops.map(\.conditions), [["Not: Killed by a player"], ["Killed by a player"]])
        XCTAssertEqual(branched.drops.map(\.amount.resultDetails), [[], ["With Looting I: 2; II: 3; III: 4"]])
        let root: [String: Any] = [
            "pools": [
                [
                    "entries": [
                        [
                            "type": "minecraft:loot_table", "value": "example:source", "functions": [set(2, add: true)],
                        ]
                    ]
                ]
            ]
        ]
        let referenced = try ResourceRecipes.loot(root, tables: { _ in self.table([uniformBonus(2), self.ore()]) })
        XCTAssertEqual(referenced.drops.first?.amount.resultDetails.first, "With Fortune I: 3–8; II: 3–17; III: 3–30")
        let smelted = try ResourceRecipes.loot(
            table([set(["type": "minecraft:uniform", "min": 0, "max": 1]), looting(1), ["function": "minecraft:furnace_smelt"]]),
            smelting: { _ in ["example:cooked"] })
        XCTAssertEqual(smelted.drops.first?.identifier, "example:cooked")
        XCTAssertEqual(smelted.drops.first?.amount.resultDetails.first, "With Looting I: 1–2; II: 2–3; III: 3–4")
        let exploded = try amount([uniformBonus(1), ["function": "minecraft:explosion_decay"], set(1, add: true)])
        XCTAssertEqual(exploded.resultDetails, ["With Fortune I: 2–3; II: 2–4; III: 2–5", "Explosions can reduce the amount"])
    }

    func testNativeBlockAndEntityBonusesHaveCombinedBoundsAndRepresentativeAmounts() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let archive = try ZipArchive(url: jar)
        let source = ResourceRecipes(archives: [jar], paths: [])
        let paths = archive.entries.keys.filter {
            ($0.hasPrefix("data/minecraft/loot_table/blocks/") || $0.hasPrefix("data/minecraft/loot_table/entities/")) && $0.hasSuffix(".json")
        }
        XCTAssertEqual(paths.count, 1082)
        var functions = 0
        var affected = 0
        for path in paths.sorted() {
            let root = try JSONSerialization.jsonObject(with: XCTUnwrap(archive.read(path)))
            var local = 0
            func visit(_ value: Any) {
                if let value = value as? [String: Any] {
                    if ["minecraft:apply_bonus", "minecraft:enchanted_count_increase"].contains(value["function"] as? String ?? "") { local += 1 }
                    for child in value.values { visit(child) }
                } else if let value = value as? [Any] {
                    for child in value { visit(child) }
                }
            }
            visit(root)
            functions += local
            guard local > 0 else { continue }
            affected += 1
            let entity = path.contains("/entities/")
            let prefix = entity ? "data/minecraft/loot_table/entities/" : "data/minecraft/loot_table/blocks/"
            let id = "minecraft:" + String(path.dropFirst(prefix.count).dropLast(5))
            let loot = try XCTUnwrap(source.loot(for: id, entity: entity))
            XCTAssertTrue(loot.unresolved.isEmpty, path)
            for drop in loot.drops where drop.amount.adjustments.contains(where: { if case .bonus = $0 { true } else { false } }) {
                XCTAssertTrue(drop.amount.resultDetails.first?.hasPrefix("With ") == true, path)
                XCTAssertFalse(drop.amount.resultDetails.contains { $0.contains("Unknown") }, path)
            }
        }
        XCTAssertEqual(functions, 103)
        XCTAssertEqual(affected, 76)
        let examples = [
            ("cow", true, "leather", "With Looting I: 0–3; II: 0–4; III: 0–5"),
            ("chicken", true, "feather", "With Looting I: 0–3; II: 0–4; III: 0–5"),
            ("diamond_ore", false, "diamond", "With Fortune I: 1–2; II: 1–3; III: 1–4"),
            ("redstone_ore", false, "redstone", "With Fortune I: 4–6; II: 4–7; III: 4–8"),
            ("stray", true, "tipped_arrow", "With Looting I: 0–1; II: 0–1; III: 0–1"),
        ]
        for (id, entity, item, expected) in examples {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + id, entity: entity))
            XCTAssertTrue(loot.drops.contains { $0.identifier == "minecraft:" + item && $0.amount.resultDetails.first == expected }, id)
        }
        print("NATIVE_LOOT_TOTALS tables=\(paths.count) affected=\(affected) bonus_functions=\(functions)")
    }

    private func set(_ count: Any, add: Bool = false) -> [String: Any] { ["function": "minecraft:set_count", "count": count, "add": add] }
    private func limit(_ maximum: Int) -> [String: Any] { ["function": "minecraft:limit_count", "limit": ["max": maximum]] }
    private func ore() -> [String: Any] { ["function": "minecraft:apply_bonus", "enchantment": "minecraft:fortune", "formula": "minecraft:ore_drops"] }
    private func uniformBonus(_ multiplier: Int) -> [String: Any] {
        [
            "function": "minecraft:apply_bonus", "enchantment": "minecraft:fortune", "formula": "minecraft:uniform_bonus_count",
            "parameters": ["bonusMultiplier": multiplier],
        ]
    }
    private func looting(_ count: Any) -> [String: Any] { ["function": "minecraft:enchanted_count_increase", "count": count] }
    private func table(_ effects: [[String: Any]]) -> [String: Any] {
        ["pools": [["rolls": 1, "entries": [["type": "minecraft:item", "name": "example:item", "functions": effects]]]]]
    }
    private func amount(_ effects: [[String: Any]]) throws -> LootCount { try XCTUnwrap(ResourceRecipes.loot(table(effects)).drops.first).amount }
}
