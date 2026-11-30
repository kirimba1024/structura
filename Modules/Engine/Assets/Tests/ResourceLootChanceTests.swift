import Assets
import Foundation
import XCTest

final class ResourceLootChanceTests: XCTestCase {
    func testScalarAndConstantProviderChancesUseNativeFloatsAndKeepPositiveTinyValuesVisible() throws {
        let providers: [Any] = [0.125, ["type": "minecraft:constant", "value": 0.125]]
        for raw in providers {
            XCTAssertEqual(try loot(chance(raw)).drops.first?.conditions, ["Condition chance: 12.5%"])
        }
        XCTAssertEqual(try loot(chance(0.33333334)).drops.first?.conditions, ["Condition chance: ≈33.33%"])
        XCTAssertEqual(try loot(chance(1e-10)).drops.first?.conditions.map { $0.replacingOccurrences(of: "E", with: "e") }, ["Condition chance: 1e-08%"])
        for value in [-1, 0] { XCTAssertTrue(try loot(chance(value)).drops.isEmpty) }
        for value in [1.0, 2, 0.999999999] { XCTAssertEqual(try loot(chance(value)).drops.first?.conditions, []) }
        let root: [String: Any] = [
            "pools": [["rolls": 1, "entries": [["type": "minecraft:alternatives", "children": [item("never", conditions: [chance(0)]), item("fallback")]]]]]
        ]
        XCTAssertEqual(try ResourceRecipes.loot(root).drops.map(\.identifier), ["example:fallback"])
    }

    func testFortuneTablesUseTheLevelIndexAndClampOnlyToTheLastAvailableValue() throws {
        let cases: [([Double], String)] = [
            ([0.1, 0.14285715, 0.25, 1], "Condition chance without Fortune: 10%; I: ≈14.29%; II: 25%; III: 100%"),
            ([0.5], "Condition chance without Fortune: 50%; I: 50%; II: 50%; III: 50%"),
            ([0.1, 0.2], "Condition chance without Fortune: 10%; I: 20%; II: 20%; III: 20%"),
            ([0.1, 0.2, 0.3, 0.4, 0.9], "Condition chance without Fortune: 10%; I: 20%; II: 30%; III: 40%"),
            ([-1, 0.5, 2, 0.75], "Condition chance without Fortune: 0%; I: 50%; II: 100%; III: 75%"),
        ]
        for (values, expected) in cases { XCTAssertEqual(try loot(tableChance(values)).drops.first?.conditions, [expected]) }
    }

    func testLootingUsesTheSeparateUnenchantedValueAndFloatLinearFormulaAboveLevelOne() throws {
        let cases: [(Double, Double, Double, String)] = [
            (0.025, 0.035, 0.01, "Condition chance without Looting: 2.5%; I: 3.5%; II: 4.5%; III: 5.5%"),
            (0.11, 0.13, 0.02, "Condition chance without Looting: 11%; I: 13%; II: 15%; III: 17%"),
            (0.1, 0.13, 0.03, "Condition chance without Looting: 10%; I: 13%; II: 16%; III: 19%"),
            (0.5, 0.5625, 0.0625, "Condition chance without Looting: 50%; I: 56.25%; II: 62.5%; III: 68.75%"),
        ]
        for (base, first, increment, expected) in cases {
            let condition = enchanted(base, ["type": "minecraft:linear", "base": first, "per_level_above_first": increment])
            XCTAssertEqual(try loot(condition).drops.first?.conditions, [expected])
        }
        XCTAssertEqual(try loot(enchanted(0.1, 0.5)).drops.first?.conditions, ["Condition chance without Looting: 10%; I: 50%; II: 50%; III: 50%"])
        let clamped = enchanted(0, ["type": "minecraft:linear", "base": 0.6, "per_level_above_first": 0.6])
        XCTAssertEqual(try loot(clamped).drops.first?.conditions, ["Condition chance without Looting: 0%; I: 60%; II: 100%; III: 100%"])
    }

    func testUnknownProvidersKeepKnownBaseChanceAndCompoundNegationKeepsTheChanceAsACondition() throws {
        XCTAssertEqual(try loot(chance(["type": "minecraft:score"])).drops.first?.conditions, ["Condition chance: Unknown (number provider)"])
        XCTAssertEqual(
            try loot(enchanted(0.25, ["type": "example:unknown"])).drops.first?.conditions,
            ["Condition chance without Looting: 25%; I: Unknown; II: Unknown; III: Unknown"])
        let compound: [String: Any] = [
            "condition": "minecraft:inverted",
            "term": ["condition": "minecraft:all_of", "terms": [["condition": "minecraft:killed_by_player"], chance(0.125)]],
        ]
        XCTAssertEqual(try loot(compound).drops.first?.conditions, ["Not: (Killed by a player and Condition chance: 12.5%)"])
    }

    func testCertaintiesUseAllTableLevelsAndBothUnenchantedAndEnchantedBranches() throws {
        XCTAssertTrue(try loot(tableChance([0, -1])).drops.isEmpty)
        XCTAssertEqual(try loot(tableChance([1, 2])).drops.first?.conditions, [])
        XCTAssertNotNil(try loot(tableChance([0, 0, 0, 0, 0.5])).drops.first)
        XCTAssertTrue(try loot(enchanted(0, 0)).drops.isEmpty)
        XCTAssertEqual(try loot(enchanted(1, 2)).drops.first?.conditions, [])
        XCTAssertTrue(try loot(enchanted(0, ["type": "minecraft:linear", "base": 0, "per_level_above_first": -1])).drops.isEmpty)
        XCTAssertEqual(try loot(enchanted(1, ["type": "minecraft:linear", "base": 1, "per_level_above_first": 1])).drops.first?.conditions, [])
        let later = try loot(enchanted(0, ["type": "minecraft:linear", "base": -100, "per_level_above_first": 1]))
        XCTAssertEqual(later.drops.first?.conditions, ["Condition chance without Looting: 0%; I: 0%; II: 0%; III: 0%"])
        XCTAssertEqual(try loot(enchanted(0, 1)).drops.first?.conditions, ["Condition chance without Looting: 0%; I: 100%; II: 100%; III: 100%"])
        XCTAssertNotNil(try loot(enchanted(0, ["type": "example:unknown"])).drops.first)
    }

    func testMalformedFiniteNumericFieldsAndOversizedProfilesFailVisibly() throws {
        let invalid: [Any] = [true, "0.5", Double.infinity, Double.nan, ["value": 0.5]]
        for value in invalid { XCTAssertThrowsError(try loot(chance(value))) }
        let invalidTables: [[Any]] = [[], [true], [0.5, "bad"], Array(repeating: 0.5, count: 65)]
        for values in invalidTables { XCTAssertThrowsError(try loot(tableChance(values))) }
        XCTAssertThrowsError(try loot(enchanted(0.25, ["type": "minecraft:linear", "base": 0.5])))
        for value in [-0.01, 1.01] { XCTAssertThrowsError(try loot(enchanted(value, 0.5))) }
        var missing = tableChance([0.5])
        missing.removeValue(forKey: "enchantment")
        XCTAssertThrowsError(try loot(missing))
    }

    func testChanceFieldsShareTheExistingQueryBudgetAndRemainCancellable() throws {
        let condition = tableChance(Array(repeating: 0.5, count: 64))
        let root: [String: Any] = ["pools": [["rolls": 1, "entries": (0..<257).map { item("item\($0)", conditions: [condition]) }]]]
        XCTAssertThrowsError(try ResourceRecipes.loot(root)) { XCTAssertTrue($0.localizedDescription.contains("16384")) }
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                table(item("item", conditions: [condition])),
                check: {
                    checks += 1
                    if checks == 12 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 12)
    }

    func testNativeRareMobDropsAndFortuneLeavesExposeTheirActualChanceProfiles() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let source = ResourceRecipes(archives: [jar], paths: [])
        let mobs = [
            ("zombie", "iron_ingot", "Condition chance without Looting: 2.5%; I: 3.5%; II: 4.5%; III: 5.5%"),
            ("drowned", "copper_ingot", "Condition chance without Looting: 11%; I: 13%; II: 15%; III: 17%"),
            ("rabbit", "rabbit_foot", "Condition chance without Looting: 10%; I: 13%; II: 16%; III: 19%"),
            ("shulker", "shulker_shell", "Condition chance without Looting: 50%; I: 56.25%; II: 62.5%; III: 68.75%"),
        ]
        for (target, item, expected) in mobs {
            let value = try XCTUnwrap(source.loot(for: "minecraft:" + target, entity: true))
            XCTAssertTrue(value.drops.contains { $0.identifier == "minecraft:" + item && $0.conditions.contains(expected) }, target)
        }
        let leaves = try XCTUnwrap(source.loot(for: "minecraft:oak_leaves", entity: false))
        let examples = [
            "minecraft:oak_sapling": "Condition chance without Fortune: 5%; I: 6.25%; II: ≈8.333%; III: 10%",
            "minecraft:stick": "Condition chance without Fortune: 2%; I: ≈2.222%; II: 2.5%; III: ≈3.333%",
            "minecraft:apple": "Condition chance without Fortune: 0.5%; I: ≈0.5556%; II: 0.625%; III: ≈0.8333%",
        ]
        for (item, expected) in examples { XCTAssertTrue(leaves.drops.contains { $0.identifier == item && $0.conditions.contains(expected) }, item) }
    }

    func testNativeItemChancesCombineWeightsEmptyStacksAndRepeatedRolls() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let source = ResourceRecipes(archives: [jar], paths: [])
        func result(_ entity: String, _ item: String, condition: (ResourceRecipes.Drop) -> Bool = { _ in true }) throws -> ResourceRecipes.Outcome {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + entity, entity: true))
            return try XCTUnwrap(loot.drops.first { $0.identifier == "minecraft:" + item && condition($0) }?.outcome)
        }
        let iron = try result("zombie", "iron_ingot")
        for (actual, expected) in zip(iron.chances, [0.025, 0.035, 0.045, 0.055]) {
            XCTAssertEqual(actual, expected / 3, accuracy: 1e-7)
        }
        let gunpowder = try result("creeper", "gunpowder")
        for (actual, expected) in zip(gunpowder.chances, [2.0 / 3, 5.0 / 6, 11.0 / 12, 17.0 / 18]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-7)
        }
        XCTAssertEqual(try result("creeper", "music_disc_13").chances[0], 1.0 / 12, accuracy: 1e-7)
        XCTAssertEqual(try result("elder_guardian", "tide_armor_trim_smithing_template").chances[0], 0.2, accuracy: 1e-7)
        let cod = try result("guardian", "cod") { $0.conditions.contains("Killed by a player") }
        XCTAssertEqual(cod.chances[0], 0.025 * 0.60, accuracy: 1e-7)
        XCTAssertEqual(try result("polar_bear", "salmon").chances[0], 0.25 * 2.0 / 3, accuracy: 1e-7)
        let sticks = try result("witch", "stick")
        let miss = 1 - (2.0 / 7) * (2.0 / 3)
        XCTAssertEqual(sticks.chances[0], 1 - (miss + miss * miss + miss * miss * miss) / 3, accuracy: 1e-7)
        XCTAssertEqual(sticks.repeatedBaseAmount, 0...6)
    }

    func testUnresolvedCompetitionAndMixedNegationKeepItemOddsUnknown() throws {
        let player: [String: Any] = ["condition": "minecraft:killed_by_player"]
        let entries = [item("only_if_player", conditions: [player]), item("unconditional")]
        let contested: [String: Any] = ["type": "minecraft:entity", "pools": [["rolls": 1, "entries": entries]]]
        XCTAssertTrue(try ResourceRecipes.loot(contested).drops.allSatisfy { $0.outcome == nil })

        let mixed: [String: Any] = [
            "condition": "minecraft:inverted",
            "term": ["condition": "minecraft:all_of", "terms": [player, chance(0.25)]],
        ]
        let table: [String: Any] = [
            "type": "minecraft:entity", "pools": [["rolls": 1, "entries": [item("conditional", conditions: [mixed])]]],
        ]
        XCTAssertNil(try ResourceRecipes.loot(table).drops.first?.outcome)
    }

    private func chance(_ value: Any) -> [String: Any] { ["condition": "minecraft:random_chance", "chance": value] }
    private func tableChance(_ values: Any) -> [String: Any] { ["condition": "minecraft:table_bonus", "enchantment": "minecraft:fortune", "chances": values] }
    private func enchanted(_ base: Double, _ value: Any) -> [String: Any] {
        [
            "condition": "minecraft:random_chance_with_enchanted_bonus", "enchantment": "minecraft:looting", "unenchanted_chance": base,
            "enchanted_chance": value,
        ]
    }
    private func item(_ id: String, conditions: [[String: Any]] = []) -> [String: Any] {
        ["type": "minecraft:item", "name": "example:" + id, "conditions": conditions]
    }
    private func table(_ item: [String: Any]) -> [String: Any] { ["pools": [["rolls": 1, "entries": [item]]]] }
    private func loot(_ condition: [String: Any]) throws -> ResourceRecipes.Loot { try ResourceRecipes.loot(table(item("item", conditions: [condition]))) }
}
