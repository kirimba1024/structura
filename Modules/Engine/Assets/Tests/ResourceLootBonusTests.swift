import Assets
import Foundation
import XCTest

final class ResourceLootBonusTests: XCTestCase {
    func testOreMultipliersAndUniformBonusesHaveSeparateBoundsAtEachLevel() throws {
        let ore = try amount([bonus("ore_drops")])
        XCTAssertEqual(ore.range, 1...1)
        XCTAssertEqual(ore.details, ["Fortune I: ×1–2; II: ×1–3; III: ×1–4"])
        let dust = try amount([set(4), bonus("uniform_bonus_count", ["bonusMultiplier": 2])])
        XCTAssertEqual(dust.range, 4...4)
        XCTAssertEqual(dust.details, ["Fortune I: +0–2; II: +0–4; III: +0–6"])
        XCTAssertTrue(try amount([bonus("uniform_bonus_count", ["bonusMultiplier": 0])]).details.isEmpty)
    }

    func testBinomialExtraTrialsStayInTheBaseAndAreNotAddedToEachLevelAgain() throws {
        let cases: [(Int, Double, ClosedRange<Int>, String?)] = [
            (3, 0.5, 1...4, "Fortune I: +0–1; II: +0–2; III: +0–3"),
            (3, 1, 4...4, "Fortune I: +1; II: +2; III: +3"),
            (-1, 0.5, 1...1, "Fortune I: +0; II: +0–1; III: +0–2"),
            (3, 0, 1...1, nil),
        ]
        for (extra, probability, base, description) in cases {
            let value = try amount([bonus("binomial_with_bonus_count", ["extra": extra, "probability": probability])])
            XCTAssertEqual(value.range, base)
            XCTAssertEqual(value.details, description.map { [$0] } ?? [])
        }
    }

    func testLootingRoundsTheScaledNativeFloatAndRespectsUniformsExclusiveMaximum() throws {
        let cases: [(Any, String)] = [
            (uniform(0, 1), "Looting I: +0–1; II: +0–2; III: +0–3"),
            (uniform(1, 2), "Looting I: +1–2; II: +2–4; III: +3–6"),
            (uniform(0, 0.5), "Looting I: +0; II: +0–1; III: +0–1"),
            (0.5, "Looting I: +1; II: +1; III: +2"),
            (uniform(1, 0), "Looting I: +1; II: +2; III: +3"),
            (2.49999999, "Looting I: +3; II: +5; III: +8"),
            (["type": "minecraft:binomial", "n": 2, "p": 0.5], "Looting I: +0–2; II: +0–4; III: +0–6"),
            (-0.5, "Looting I: +0; II: -1; III: -1"),
        ]
        for (count, expected) in cases {
            let value = try amount([looting(count)])
            XCTAssertEqual(value.range, 1...1)
            XCTAssertEqual(value.details, [expected], "\(count)")
        }
    }

    func testLootingCapsApplyOnlyWithTheEnchantmentAndLaterLimitsOrReplacementKeepTheirOrder() throws {
        var capped = looting(0)
        capped["limit"] = 1
        let value = try amount([set(4), capped])
        XCTAssertEqual(value.range, 4...4)
        XCTAssertEqual(value.details, ["Looting I: +0; II: +0; III: +0 (count cap: 1)"])
        var increase = looting(uniform(0, 1))
        increase["limit"] = 1
        let limited = try amount([increase, ["function": "minecraft:limit_count", "limit": ["max": 2]]])
        XCTAssertEqual(limited.details, ["Looting I: +0–1; II: +0–2; III: +0–3 (count cap: 1)", "Count limit: 0…2"])
        let reset = try amount([increase, set(7)])
        XCTAssertEqual(reset.range, 7...7)
        XCTAssertTrue(reset.details.isEmpty)
        let duplicate = try amount([looting(1), looting(1)])
        XCTAssertEqual(duplicate.details, Array(repeating: "Looting I: +1; II: +2; III: +3", count: 2))
    }

    func testOnlyPositiveBonusesCanReviveAnEmptyOutcomeAndConditionalBonusesKeepBothBranches() throws {
        for effect in [looting(0), looting(-1), bonus("ore_drops"), bonus("uniform_bonus_count", ["bonusMultiplier": 0])] {
            XCTAssertTrue(try result([set(0), effect]).drops.isEmpty)
        }
        let positive = try amount([set(0), looting(1)])
        XCTAssertEqual(positive.range, 0...0)
        XCTAssertEqual(positive.details, ["Looting I: +1; II: +2; III: +3"])
        XCTAssertTrue(try result([looting(1), ["function": "minecraft:limit_count", "limit": ["max": 0]]]).drops.isEmpty)
        var conditional = looting(1)
        conditional["conditions"] = [["condition": "minecraft:killed_by_player"]]
        let drops = try result([conditional]).drops
        XCTAssertEqual(drops.map(\.amount.details), [[], ["Looting I: +1; II: +2; III: +3"]])
        XCTAssertEqual(drops.map(\.conditions), [["Not: Killed by a player"], ["Killed by a player"]])
    }

    func testUnsupportedProvidersOverflowMalformedParametersAndCancellationDoNotInventBonuses() throws {
        let score: [String: Any] = ["type": "minecraft:score", "target": "this", "score": "amount"]
        XCTAssertEqual(try amount([looting(score)]).details, ["Affected by Looting"])
        XCTAssertEqual(try amount([looting(uniform(uniform(0, 1), 2))]).details, ["Affected by Looting"])
        XCTAssertEqual(try amount([bonus("uniform_bonus_count", ["bonusMultiplier": Int32.max])]).details, ["Affected by Fortune"])
        XCTAssertEqual(try amount([bonus("binomial_with_bonus_count", ["extra": Int32.max, "probability": 0])]).details, ["Affected by Fortune"])
        let unknown = try amount([bonus("unknown")])
        XCTAssertNil(unknown.range)
        XCTAssertEqual(unknown.details, ["Affected by Fortune"])
        let malformed: [Any] = [true, 0.5, "1", ["type": "minecraft:constant", "value": 1], Int64(Int32.max) + 1]
        for raw in malformed {
            XCTAssertThrowsError(try amount([bonus("uniform_bonus_count", ["bonusMultiplier": raw])]))
            var effect = looting(1)
            effect["limit"] = raw
            XCTAssertThrowsError(try amount([effect]))
        }
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                table([looting(uniform(0, 1))]),
                check: {
                    checks += 1
                    if checks == 8 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
    }

    private func bonus(_ formula: String, _ parameters: [String: Any] = [:]) -> [String: Any] {
        ["function": "minecraft:apply_bonus", "enchantment": "minecraft:fortune", "formula": "minecraft:" + formula, "parameters": parameters]
    }

    private func looting(_ count: Any) -> [String: Any] {
        ["function": "minecraft:enchanted_count_increase", "enchantment": "minecraft:looting", "count": count]
    }

    private func set(_ count: Any) -> [String: Any] { ["function": "minecraft:set_count", "count": count] }
    private func uniform(_ minimum: Any, _ maximum: Any) -> [String: Any] { ["type": "minecraft:uniform", "min": minimum, "max": maximum] }
    private func table(_ effects: [[String: Any]]) -> [String: Any] {
        ["pools": [["rolls": 1, "entries": [["type": "minecraft:item", "name": "example:item", "functions": effects]]]]]
    }
    private func result(_ effects: [[String: Any]]) throws -> ResourceRecipes.Loot { try ResourceRecipes.loot(table(effects)) }
    private func amount(_ effects: [[String: Any]]) throws -> LootCount {
        let loot = try result(effects)
        return try XCTUnwrap(loot.drops.first).amount
    }
}
