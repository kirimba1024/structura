import Assets
import Foundation
import XCTest

final class ResourceLootConditionTests: XCTestCase {
    private let player: [String: Any] = ["condition": "minecraft:killed_by_player"]
    private let explosion: [String: Any] = ["condition": "minecraft:survives_explosion"]

    func testAlternativeFallbackNegatesTheWholeEarlierConditionAndAllPreviousBranches() throws {
        let first = item("first", conditions: [player, explosion])
        let drops = try ResourceRecipes.loot(table([composite("alternatives", [first, item("fallback")])])).drops
        XCTAssertEqual(drops.map(\.conditions), [["Killed by a player", "Survives the explosion"], ["Not: (Killed by a player and Survives the explosion)"]])
        let many = try ResourceRecipes.loot(
            table([composite("alternatives", [item("first", conditions: [player]), item("second", conditions: [explosion]), item("third")])]))
        XCTAssertEqual(
            many.drops.map(\.conditions),
            [["Killed by a player"], ["Not: Killed by a player", "Survives the explosion"], ["Not: (Killed by a player or Survives the explosion)"]])
    }

    func testNestedCompositesUseTheirOwnConditionsAndChildExpansionRatherThanChildCounts() throws {
        var nested = composite("alternatives", [item("first", conditions: [explosion])])
        nested["conditions"] = [player]
        let drops = try ResourceRecipes.loot(table([composite("alternatives", [nested, item("fallback")])])).drops
        XCTAssertEqual(drops.map(\.conditions), [["Killed by a player", "Survives the explosion"], ["Not: (Killed by a player and Survives the explosion)"]])
        var inverted = item("first", conditions: [["condition": "minecraft:inverted", "term": player]])
        let reverse = try ResourceRecipes.loot(table([composite("alternatives", [inverted, item("fallback")])]))
        XCTAssertEqual(reverse.drops.map(\.conditions), [["Not: Killed by a player"], ["Killed by a player"]])
        inverted["functions"] = [["function": "minecraft:set_count", "count": 0]]
        let empty = try ResourceRecipes.loot(table([composite("alternatives", [inverted, item("fallback")])]))
        XCTAssertEqual(empty.drops.map(\.conditions), [["Killed by a player"]])
    }

    func testNativeCompositeTruthTablesKeepPartialSequenceOutputsAndTheSingleChildGroupRule() throws {
        for kind in ["alternatives", "sequence", "group"] {
            for count in 0...3 {
                for mask in 0..<(1 << count) {
                    let passes = (0..<count).map { mask & (1 << $0) != 0 }
                    let children = passes.enumerated().map { index, pass in item("child\(index)", conditions: [constant(pass)]) }
                    var expected: [String] = []
                    let succeeds: Bool
                    switch kind {
                    case "alternatives":
                        if let first = passes.firstIndex(of: true) { expected = ["example:child\(first)"] }
                        succeeds = passes.contains(true)
                    case "sequence":
                        for index in 0..<count {
                            if !passes[index] { break }
                            expected.append("example:child\(index)")
                        }
                        succeeds = passes.allSatisfy { $0 }
                    default:
                        expected = passes.enumerated().compactMap { $0.element ? "example:child\($0.offset)" : nil }
                        succeeds = count == 1 ? passes[0] : true
                    }
                    if !succeeds { expected.append("example:fallback") }
                    let loot = try ResourceRecipes.loot(table([composite("alternatives", [composite(kind, children), item("fallback")])]))
                    XCTAssertEqual(loot.drops.map(\.identifier), expected, "\(kind), count \(count), mask \(mask)")
                    XCTAssertTrue(loot.drops.allSatisfy { $0.conditions.isEmpty })
                }
            }
        }
    }

    func testSuccessfulEmptyZeroCountTagsAndTablesPreventReadingUnreachableAlternatives() throws {
        var zero = item("zero")
        zero["functions"] = [["function": "minecraft:set_count", "count": 0]]
        let firsts: [[String: Any]] = [
            ["type": "minecraft:empty"], zero, ["type": "minecraft:tag", "name": "example:empty"], ["type": "minecraft:loot_table", "value": "example:empty"],
        ]
        for first in firsts {
            var reads: [String] = []
            let loot = try ResourceRecipes.loot(
                table([composite("alternatives", [first, ["type": "minecraft:loot_table", "value": "example:unreachable"]])]),
                tables: { name in
                    reads.append(name)
                    return [:]
                }, tags: { _ in ["values": []] })
            XCTAssertTrue(loot.drops.isEmpty)
            XCTAssertTrue(loot.unresolved.isEmpty)
            XCTAssertEqual(reads, first["type"] as? String == "minecraft:loot_table" ? ["example:empty"] : [])
        }
    }

    func testUnknownExpansionStaysPartialAndDisplayLabelsDoNotBecomeBooleanIdentity() throws {
        let unknown = try ResourceRecipes.loot(table([composite("alternatives", [["type": "example:special"], item("fallback")])]))
        XCTAssertEqual(unknown.unresolved, ["example:special"])
        XCTAssertEqual(unknown.drops.map(\.identifier), ["example:fallback"])
        XCTAssertEqual(unknown.drops.first?.conditions, ["Not: Previous example:special entry expanded"])
        let sameLabels = try ResourceRecipes.loot(
            table([
                composite(
                    "alternatives",
                    [
                        item("first", conditions: [["condition": "first:same"]]), item("second", conditions: [["condition": "second:same"]]), item("fallback"),
                    ])
            ]))
        XCTAssertEqual(sameLabels.drops.map(\.identifier), ["example:first", "example:second", "example:fallback"])
        XCTAssertEqual(sameLabels.drops.last?.conditions, ["Not: (Loot condition: same or Loot condition: same)"])
    }

    func testSpecificToolLevelsBlockPropertiesAndUnsupportedPredicatePartsRemainVisible() throws {
        let tool: [String: Any] = [
            "condition": "minecraft:match_tool",
            "predicate": [
                "items": "minecraft:shears", "components": ["minecraft:damage": 0],
                "predicates": [
                    "minecraft:enchantments": [
                        ["enchantments": ["minecraft:silk_touch", "minecraft:fortune"], "levels": ["min": 1, "max": 3]],
                        ["enchantments": "minecraft:unbreaking", "levels": 2],
                    ]
                ],
            ],
        ]
        let block: [String: Any] = ["condition": "minecraft:block_state_property", "block": "minecraft:wheat", "properties": ["age": "7"]]
        let loot = try ResourceRecipes.loot(table([item("item", conditions: [tool, block])]))
        XCTAssertEqual(
            loot.drops.first?.conditions,
            [
                "(Tool: Shears and Enchantment: (Silk Touch or Fortune) (level 1…3) and Unbreaking (level 2) and Additional tool conditions)",
                "Block state: Wheat · age = 7",
            ])
        let never = try ResourceRecipes.loot(table([item("item", conditions: [constant(false)])]))
        XCTAssertTrue(never.drops.isEmpty)
        var function = ["function": "minecraft:set_count", "count": 7, "conditions": [constant(false)]] as [String: Any]
        var entry = item("item")
        entry["functions"] = [function]
        XCTAssertEqual(try ResourceRecipes.loot(table([entry])).drops.first?.amount.range, 1...1)
        function["conditions"] = [constant(true)]
        entry["functions"] = [function]
        XCTAssertEqual(try ResourceRecipes.loot(table([entry])).drops.first?.amount.range, 7...7)
    }

    func testMalformedDeepWideAndCancelledConditionsFailWithinTheExistingWorkBudget() throws {
        let invalidLevels: [Any] = [true, 0.5, "1"]
        for level in invalidLevels {
            let tool: [String: Any] = [
                "condition": "minecraft:match_tool",
                "predicate": ["predicates": ["minecraft:enchantments": [["enchantments": "minecraft:fortune", "levels": level]]]],
            ]
            XCTAssertThrowsError(try ResourceRecipes.loot(table([item("item", conditions: [tool])])))
        }
        for condition in [["condition": "minecraft:inverted"], ["condition": "minecraft:any_of", "terms": "invalid"]] as [[String: Any]] {
            XCTAssertThrowsError(try ResourceRecipes.loot(table([item("item", conditions: [condition])])))
        }
        var deep = player
        for _ in 0..<16 { deep = ["condition": "minecraft:inverted", "term": deep] }
        XCTAssertThrowsError(try ResourceRecipes.loot(table([item("item", conditions: [deep])])))
        let wide: [String: Any] = [
            "condition": "minecraft:any_of",
            "terms": Array(repeating: ["condition": "minecraft:any_of", "terms": Array(repeating: player, count: 64)] as [String: Any], count: 64),
        ]
        XCTAssertThrowsError(try ResourceRecipes.loot(table([item("item", conditions: [wide])]))) {
            XCTAssertTrue($0.localizedDescription.contains("256 nodes"))
        }
        let huge: [String: Any] = ["condition": "minecraft:any_of", "terms": Array(repeating: wide, count: 64)]
        XCTAssertThrowsError(try ResourceRecipes.loot(table([item("item", conditions: [huge])]))) { XCTAssertTrue($0.localizedDescription.contains("16384")) }
        var checks = 0
        XCTAssertThrowsError(
            try ResourceRecipes.loot(
                table([item("item", conditions: [wide])]),
                check: {
                    checks += 1
                    if checks == 12 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 12)
    }

    func testNativeOreLeavesAndWheatExposeExactToolAndStateBranchConditions() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let source = ResourceRecipes(archives: [jar], paths: [])
        let ore = try XCTUnwrap(source.loot(for: "minecraft:diamond_ore", entity: false))
        XCTAssertEqual(ore.drops.first { $0.identifier == "minecraft:diamond_ore" }?.conditions, ["Enchantment: Silk Touch (level ≥ 1)"])
        XCTAssertEqual(ore.drops.first { $0.identifier == "minecraft:diamond" }?.conditions, ["Not: Enchantment: Silk Touch (level ≥ 1)"])
        let leaves = try XCTUnwrap(source.loot(for: "minecraft:oak_leaves", entity: false))
        XCTAssertEqual(leaves.drops.first { $0.identifier == "minecraft:oak_leaves" }?.conditions, ["(Tool: Shears or Enchantment: Silk Touch (level ≥ 1))"])
        XCTAssertTrue(
            leaves.drops.filter { $0.identifier != "minecraft:oak_leaves" }.allSatisfy {
                $0.conditions.contains("Not: (Tool: Shears or Enchantment: Silk Touch (level ≥ 1))")
            })
        let wheat = try XCTUnwrap(source.loot(for: "minecraft:wheat", entity: false))
        XCTAssertEqual(wheat.drops.first { $0.identifier == "minecraft:wheat" }?.conditions, ["Block state: Wheat · age = 7"])
        XCTAssertTrue(wheat.drops.contains { $0.identifier == "minecraft:wheat_seeds" && $0.conditions == ["Not: Block state: Wheat · age = 7"] })
        XCTAssertTrue(wheat.drops.contains { $0.identifier == "minecraft:wheat_seeds" && $0.conditions == ["Block state: Wheat · age = 7"] })
    }

    private func constant(_ value: Bool) -> [String: Any] { ["condition": value ? "minecraft:all_of" : "minecraft:any_of", "terms": []] }
    private func item(_ id: String, conditions: [[String: Any]] = []) -> [String: Any] {
        ["type": "minecraft:item", "name": "example:" + id, "conditions": conditions]
    }
    private func composite(_ type: String, _ children: [[String: Any]]) -> [String: Any] { ["type": "minecraft:" + type, "children": children] }
    private func table(_ entries: [[String: Any]]) -> [String: Any] { ["pools": [["rolls": 1, "entries": entries]]] }
}
