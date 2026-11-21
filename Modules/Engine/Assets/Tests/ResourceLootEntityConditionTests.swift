import Assets
import Formats
import Foundation
import XCTest

final class ResourceLootEntityConditionTests: XCTestCase {
    func testRaiderDefaultsRequireBothCaptainAndAssignedOrNearbyRaidStates() throws {
        for captain in [false, true] {
            for raid in [false, true] {
                let role = captain ? "Entity is a raid captain" : "Entity is a raider (not a captain)"
                let expected = role + (raid ? " with an assigned or nearby raid" : " without an assigned or nearby raid")
                let condition = entity(["type_specific": ["type": "minecraft:raider", "is_captain": captain, "has_raid": raid]])
                XCTAssertEqual(try loot(condition).drops.first?.conditions, [expected])
            }
        }
        XCTAssertEqual(
            try loot(entity(["type_specific": ["type": "minecraft:raider", "is_captain": true]])).drops.first?.conditions,
            ["Entity is a raid captain without an assigned or nearby raid"])
        XCTAssertEqual(
            try loot(entity(["type_specific": ["type": "minecraft:raider"]])).drops.first?.conditions,
            ["Entity is a raider (not a captain) without an assigned or nearby raid"])
        let unknown = entity(["type_specific": ["type": "minecraft:raider", "is_captain": true, "future": true]])
        XCTAssertEqual(
            try loot(unknown).drops.first?.conditions,
            ["(Entity is a raid captain without an assigned or nearby raid and Additional entity subtype properties)"])
    }

    func testSlimeBoundsKeepTheSharedMagmaCubeFamilyAndUnknownParts() throws {
        let cases: [(Any, String)] = [
            (1, "Entity size = 1 (slimes and magma cubes)"),
            (["min": 2], "Entity size ≥ 2 (slimes and magma cubes)"),
            (["max": 4], "Entity size ≤ 4 (slimes and magma cubes)"),
            (["min": 1, "max": 4], "Entity size 1…4 (slimes and magma cubes)"),
            ([String: Any](), "Entity is a slime or magma cube"),
        ]
        for (size, expected) in cases {
            XCTAssertEqual(try loot(entity(["type_specific": ["type": "minecraft:slime", "size": size]])).drops.first?.conditions, [expected])
        }
        XCTAssertEqual(
            try loot(entity(["type_specific": ["type": "minecraft:slime"]])).drops.first?.conditions, ["Entity is a slime or magma cube"])
        let partial = entity(["type_specific": ["type": "minecraft:slime", "size": ["min": 2, "future": true]]])
        XCTAssertEqual(
            try loot(partial).drops.first?.conditions,
            ["(Entity size ≥ 2 (slimes and magma cubes) and Additional entity slime size conditions)"])
    }

    func testAbsentEntityPredicateIsUnconditionalWhileEmptyPredicateRequiresItsTarget() throws {
        let noPredicate = entity(nil)
        XCTAssertTrue(try loot(noPredicate).drops.first?.conditions.isEmpty == true)
        XCTAssertEqual(try loot(entity([:])).drops.first?.conditions, ["Entity is present"])
        for (target, subject) in [("attacker", "Killer"), ("direct_attacker", "Direct attacker"), ("attacking_player", "Attacking player")] {
            XCTAssertEqual(try loot(entity([:], target: target)).drops.first?.conditions, [subject + " is present"])
        }
        let first: [String: Any] = ["type": "minecraft:item", "name": "example:first", "conditions": [noPredicate]]
        let unreachable: [String: Any] = ["type": "minecraft:loot_table", "value": "example:unreachable"]
        let result = try ResourceRecipes.loot(
            ["pools": [["rolls": 1, "entries": [["type": "minecraft:alternatives", "children": [first, unreachable]]]]]],
            tables: { _ in
                XCTFail("An unconditional successful entry must stop alternatives")
                return nil
            })
        XCTAssertEqual(result.drops.map(\.identifier), ["example:first"])
        XCTAssertTrue(result.unresolved.isEmpty)
        XCTAssertTrue(try loot(["condition": "minecraft:inverted", "term": noPredicate]).drops.isEmpty)
        let partial = entity(["flags": ["is_on_fire": true], "type": ["minecraft:frog"], "future": true])
        XCTAssertEqual(
            try loot(partial).drops.first?.conditions,
            ["(Entity is on fire and Additional entity type conditions and Additional entity properties)"])
    }

    func testDamageSourceEntitiesFrogVariantsTagsAndNegationKeepTheirOwnSubjects() throws {
        for variant in ["warm", "cold", "temperate"] {
            let condition = damage([
                "source_entity": ["type": "minecraft:frog", "type_specific": ["type": "minecraft:frog", "variant": "minecraft:" + variant]]
            ])
            let expected = "(Damage source entity: Frog and Damage source entity frog variant: " + variant.capitalized + ")"
            XCTAssertEqual(try loot(condition).drops.first?.conditions, [expected])
            XCTAssertEqual(try loot(["condition": "minecraft:inverted", "term": condition]).drops.first?.conditions, ["Not: " + expected])
        }
        let direct = damage(["source_entity": [:], "direct_entity": ["type": "minecraft:arrow"]])
        XCTAssertEqual(try loot(direct).drops.first?.conditions, ["(Damage source entity is present and Direct damage entity: Arrow)"])
        for expected in [false, true] {
            let condition = damage(["tags": [["id": "minecraft:is_lightning", "expected": expected]]])
            XCTAssertEqual(try loot(condition).drops.first?.conditions, [(expected ? "Damage type tag: " : "Damage type excludes tag: ") + "Lightning"])
        }
        let custom = damage(["source_entity": ["type_specific": ["type": "minecraft:frog", "variant": "example:CustomVariant"]]])
        XCTAssertEqual(try loot(custom).drops.first?.conditions, ["Damage source entity frog variant: example:CustomVariant"])
        let tagged = damage(["source_entity": ["type_specific": ["type": "minecraft:frog", "variant": "#minecraft:temperate"]]])
        XCTAssertEqual(try loot(tagged).drops.first?.conditions, ["Damage source entity frog variant tag: Temperate"])
        let unknown = damage(["source_entity": ["type": "minecraft:frog", "type_specific": ["type": "example:future"]], "is_direct": true])
        XCTAssertEqual(
            try loot(unknown).drops.first?.conditions,
            ["(Damage source entity: Frog and Additional damage source entity subtype conditions (example:future) and Additional damage source properties)"])
        XCTAssertEqual(try loot(damage([:])).drops.first?.conditions, ["Damage source is present"])
        XCTAssertEqual(try loot(["condition": "minecraft:damage_source_properties"]).drops.first?.conditions, ["Damage source is present"])
    }

    func testMalformedSupportedFieldsAndCancelledOrOversizedEntityRulesFailVisibly() throws {
        let invalid: [[String: Any]] = [
            entity([:], target: "unknown"), entity(["flags": "wrong"]), entity(["flags": ["is_on_fire": 1]]), entity(["equipment": ["mainhand": "wrong"]]),
            entity(["type_specific": ["type": "minecraft:raider", "is_captain": 1]]),
            entity(["type_specific": ["type": "minecraft:raider", "has_raid": "false"]]),
            entity(["type_specific": ["type": "minecraft:slime", "size": true]]), entity(["type_specific": ["type": "minecraft:slime", "size": 0.5]]),
            entity(["type_specific": ["type": "minecraft:slime", "size": ["min": 4, "max": 1]]]),
            entity(["type_specific": ["type": "minecraft:slime", "size": Double.infinity]]),
            entity(["type_specific": ["type": "minecraft:slime", "size": Double(Int32.max) + 1]]),
            entity(["type_specific": ["type": "minecraft:frog"]]),
            damage(["tags": [["id": "minecraft:is_lightning"]]]), damage(["tags": [["id": "minecraft:is_lightning", "expected": 1]]]),
            damage(["source_entity": "wrong"]), damage(["tags": "wrong"]),
        ]
        for condition in invalid { XCTAssertThrowsError(try loot(condition), "\(condition)") }
        let wide = Dictionary(uniqueKeysWithValues: (0..<65).map { ("future\($0)", true as Any) })
        XCTAssertThrowsError(try loot(entity(wide)))
        XCTAssertThrowsError(try loot(damage(["tags": Array(repeating: ["id": "minecraft:is_lightning", "expected": true] as [String: Any], count: 65)])))
        let long = String(repeating: "a", count: 257)
        XCTAssertThrowsError(try loot(entity(["type_specific": ["type": long]])))
        let condition = damage(["source_entity": ["type_specific": ["type": "minecraft:raider", "is_captain": true]]])
        var checks = 0
        XCTAssertThrowsError(
            try loot(
                condition,
                check: {
                    checks += 1
                    if checks == 7 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 7)
    }

    func testEveryNativeEntityAndDamagePredicateProfileHasConcreteConditions() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        let archive = try ZipArchive(url: jar)
        var counts: [String: Int] = [:]
        var profiles: [String: Set<Data>] = [:]
        let paths = archive.entries.keys.filter {
            ($0.hasPrefix("data/minecraft/loot_table/blocks/") || $0.hasPrefix("data/minecraft/loot_table/entities/")) && $0.hasSuffix(".json")
        }.sorted()
        XCTAssertEqual(paths.count, 1082)
        for path in paths {
            let data = try XCTUnwrap(archive.read(path))
            func visit(_ value: Any) throws {
                if let value = value as? [String: Any] {
                    if let type = value["condition"] as? String, ["minecraft:entity_properties", "minecraft:damage_source_properties"].contains(type) {
                        counts[type, default: 0] += 1
                        profiles[type, default: []].insert(try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]))
                        let conditions = try XCTUnwrap(loot(value).drops.first?.conditions)
                        XCTAssertFalse(conditions.isEmpty, path)
                        XCTAssertFalse(
                            conditions.contains { $0.contains("Additional") || $0.contains("Requires matching") || $0.contains("Loot condition:") }, path)
                    }
                    for child in value.values { try visit(child) }
                } else if let value = value as? [Any] {
                    for child in value { try visit(child) }
                }
            }
            try visit(JSONSerialization.jsonObject(with: data))
        }
        XCTAssertEqual(counts, ["minecraft:entity_properties": 44, "minecraft:damage_source_properties": 7])
        XCTAssertEqual(profiles["minecraft:entity_properties"]?.count, 7)
        XCTAssertEqual(profiles["minecraft:damage_source_properties"]?.count, 5)
        let source = ResourceRecipes(archives: [jar], paths: [])
        let pillager = try XCTUnwrap(source.loot(for: "minecraft:pillager", entity: true))
        XCTAssertEqual(pillager.drops.first?.conditions, ["Entity is a raid captain without an assigned or nearby raid"])
        let slime = try XCTUnwrap(source.loot(for: "minecraft:slime", entity: true))
        XCTAssertEqual(slime.drops.count, 2)
        XCTAssertTrue(slime.drops.allSatisfy { $0.conditions.contains("Entity size = 1 (slimes and magma cubes)") })
        XCTAssertTrue(slime.drops.contains { $0.conditions.contains("Not: Damage source entity: Frog") })
        XCTAssertTrue(slime.drops.contains { $0.conditions.contains("Damage source entity: Frog") })
        let magma = try XCTUnwrap(source.loot(for: "minecraft:magma_cube", entity: true))
        let cream = try XCTUnwrap(magma.drops.first { $0.identifier == "minecraft:magma_cream" })
        XCTAssertEqual(cream.conditions, ["Not: Damage source entity: Frog", "Entity size ≥ 2 (slimes and magma cubes)"])
        for (item, variant) in [("pearlescent", "Warm"), ("verdant", "Cold"), ("ochre", "Temperate")] {
            XCTAssertEqual(
                magma.drops.first { $0.identifier == "minecraft:" + item + "_froglight" }?.conditions,
                ["(Damage source entity: Frog and Damage source entity frog variant: " + variant + ")"])
        }
        let turtle = try XCTUnwrap(source.loot(for: "minecraft:turtle", entity: true))
        XCTAssertTrue(turtle.drops.contains { $0.identifier == "minecraft:bowl" && $0.conditions.contains("Damage type tag: Lightning") })
        print(
            "NATIVE_LOOT_ENTITY_CONDITIONS tables=\(paths.count) entity=\(counts["minecraft:entity_properties"] ?? 0) damage=\(counts["minecraft:damage_source_properties"] ?? 0) profiles=12"
        )
    }

    private func entity(_ predicate: [String: Any]?, target: String = "this") -> [String: Any] {
        var result: [String: Any] = ["condition": "minecraft:entity_properties", "entity": target]
        if let predicate { result["predicate"] = predicate }
        return result
    }
    private func damage(_ predicate: [String: Any]) -> [String: Any] { ["condition": "minecraft:damage_source_properties", "predicate": predicate] }
    private func loot(_ condition: [String: Any], check: () throws -> Void = {}) throws -> ResourceRecipes.Loot {
        try ResourceRecipes.loot(
            ["pools": [["rolls": 1, "entries": [["type": "minecraft:item", "name": "example:item", "conditions": [condition]]]]]], check: check)
    }
}
