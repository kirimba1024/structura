import AppKit
import DataUI
import Formats
import Observation
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Assets
@testable import Shell

@MainActor final class ResourceLootPresentationTests: XCTestCase {
    func testWikiAndReferenceShowTheSameConditionalRawAndCookedItemsAtCompactWidths() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let source = try XCTUnwrap(guide.recipes)
        let loot = try XCTUnwrap(source.loot(for: "minecraft:cow", entity: true))
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let expected = Dictionary(
            uniqueKeysWithValues: loot.drops.map {
                ($0.identifier, $0.conditions.isEmpty ? "No additional loot condition" : $0.conditions.joined(separator: " · "))
            })
        XCTAssertEqual(expected.count, 3)
        for width in [CGFloat(304), 416] {
            var actual: [[String: String]] = []
            var actualAmounts: [[String]] = []
            for reference in [false, true] {
                let content: AnyView
                if reference {
                    content = AnyView(
                        ResourceReference(
                            entry: try XCTUnwrap(guide.entry("minecraft:cow")), materials: materials,
                            failed: { XCTFail($0.localizedDescription) }, kind: "entity", openResource: { _ in }))
                } else {
                    content = AnyView(
                        WikiResourceFacts(
                            resource: .init(resourceID: "minecraft:cow", kind: .entity), library: library, materials: materials,
                            open: { _ in }, failed: { XCTFail($0) }))
                }
                let host = host(content, width: width)
                await waitForLayout(
                    host,
                    when: {
                        self.conditions(host).count == expected.count
                            && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                    })
                host.frame.size.height = ceil(host.fittingSize.height)
                await waitForLayout(host)
                let conditions = conditions(host)
                XCTAssertEqual(conditions, expected)
                actual.append(conditions)
                let amounts = hints(host).compactMap { $0.accessibilityHelp() }.filter { $0.hasPrefix("Loot amount · ") }.sorted()
                XCTAssertEqual(amounts.count, 3)
                XCTAssertTrue(amounts.contains { $0.hasPrefix("Loot amount · minecraft:beef\nBase amount: 1–3\nWith Looting I: 1–4; II: 1–5; III: 1–6") })
                XCTAssertTrue(
                    amounts.contains { $0.hasPrefix("Loot amount · minecraft:cooked_beef\nBase amount: 1–3\nWith Looting I: 1–4; II: 1–5; III: 1–6") })
                XCTAssertTrue(amounts.contains { $0.hasPrefix("Loot amount · minecraft:leather\nBase amount: 0–2\nWith Looting I: 0–3; II: 0–4; III: 0–5") })
                actualAmounts.append(amounts)
                let rows = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot conditions · ") == true }
                let amountRows = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot amount · ") == true }
                let buttons = hints(host).filter { $0.accessibilityHelp()?.hasSuffix("\nOpen the exact local item article.") == true }
                XCTAssertEqual(buttons.count, expected.count)
                for target in rows + amountRows + buttons {
                    let rect = target.convert(target.bounds, to: host)
                    XCTAssertGreaterThan(rect.width, 0)
                    XCTAssertGreaterThan(rect.height, 0)
                    XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                    XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
                    XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                    XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
                }
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_CARD_OUTPUT"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("loot-\(reference ? "reference" : "wiki")-\(Int(width)).png"))
                }
            }
            XCTAssertEqual(actual[0], actual[1])
            XCTAssertEqual(actualAmounts[0], actualAmounts[1])
        }
    }

    func testNativeFortuneBonusesAndLootingCapsStayReadableAtCompactWidths() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let source = try XCTUnwrap(guide.recipes)
        let targets = [
            ("diamond_ore", "diamond", false), ("redstone_ore", "redstone", false), ("wheat", "wheat_seeds", false), ("stray", "tipped_arrow", true),
        ]
        var drops: [ResourceRecipes.Drop] = []
        for (target, item, entity) in targets {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + target, entity: entity))
            drops.append(
                try XCTUnwrap(
                    loot.drops.first {
                        $0.identifier == "minecraft:" + item
                            && $0.amount.adjustments.contains { if case .bonus = $0 { true } else { false } }
                    }))
        }
        let expected = [
            "minecraft:diamond": "Fortune I: ×1–2; II: ×1–3; III: ×1–4",
            "minecraft:redstone": "Fortune I: +0–1; II: +0–2; III: +0–3",
            "minecraft:wheat_seeds": "Fortune I: +0–1; II: +0–2; III: +0–3",
            "minecraft:tipped_arrow": "Looting I: +0–1; II: +0–2; III: +0–3 (count cap: 1)",
        ]
        for drop in drops { XCTAssertTrue(drop.amount.details.contains(try XCTUnwrap(expected[drop.identifier]))) }
        XCTAssertEqual(drops[0].conditions, ["Not: Enchantment: Silk Touch (level ≥ 1)"])
        XCTAssertEqual(drops[1].conditions, ["Not: Enchantment: Silk Touch (level ≥ 1)"])
        XCTAssertEqual(drops[2].conditions, ["Block state: Wheat · age = 7"])
        let loot = ResourceRecipes.Loot(found: true, drops: drops, unresolved: [])
        for width in [CGFloat(304), 416] {
            let host = host(AnyView(ResourceLootCard(.ready(loot), materials: materials, itemName: { guide.entry($0)?.name })), width: width)
            await waitForLayout(
                host,
                when: {
                    self.hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot amount · ") == true }.count == 4
                        && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                })
            host.frame.size.height = ceil(host.fittingSize.height)
            await waitForLayout(host)
            let rows = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot amount · ") == true }
            for target in rows {
                let help = try XCTUnwrap(target.accessibilityHelp())
                let id = String(help.components(separatedBy: "\n")[0].dropFirst("Loot amount · ".count))
                XCTAssertTrue(help.contains(try XCTUnwrap(expected[id])))
                let rect = target.convert(target.bounds, to: host)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
                XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_CARD_OUTPUT"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("loot-bonuses-\(Int(width)).png"))
            }
        }
    }

    func testLeafDropsShowTheToolBranchAndItsNegationWithoutGenericAlternativeLabels() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let source = try XCTUnwrap(guide.recipes)
        let loot = try XCTUnwrap(source.loot(for: "minecraft:oak_leaves", entity: false))
        let positive = "(Tool: Shears or Enchantment: Silk Touch (level ≥ 1))"
        for width in [CGFloat(304), 416] {
            let host = host(
                AnyView(ResourceLootCard(.ready(loot), materials: materials, itemName: { guide.entry($0)?.name }, open: { _ in })), width: width)
            await waitForLayout(
                host,
                when: {
                    self.conditions(host).count == 4
                        && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                })
            host.frame.size.height = ceil(host.fittingSize.height)
            await waitForLayout(host)
            let rules = conditions(host)
            XCTAssertEqual(rules["minecraft:oak_leaves"], positive)
            for item in ["oak_sapling", "stick", "apple"] {
                XCTAssertTrue(try XCTUnwrap(rules["minecraft:" + item]).contains("Not: " + positive))
            }
            XCTAssertTrue(try XCTUnwrap(rules["minecraft:oak_sapling"]).contains("Condition chance without Fortune: 5%; I: 6.25%; II: ≈8.333%; III: 10%"))
            XCTAssertTrue(try XCTUnwrap(rules["minecraft:stick"]).contains("Condition chance without Fortune: 2%; I: ≈2.222%; II: 2.5%; III: ≈3.333%"))
            XCTAssertTrue(try XCTUnwrap(rules["minecraft:apple"]).contains("Condition chance without Fortune: 0.5%; I: ≈0.5556%; II: 0.625%; III: ≈0.8333%"))
            XCTAssertFalse(rules.values.contains { $0.contains("Earlier alternatives") })
            let targets = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot conditions · ") == true }
            XCTAssertEqual(targets.count, 4)
            for target in targets {
                let rect = target.convert(target.bounds, to: host)
                XCTAssertGreaterThan(rect.width, 0)
                XCTAssertGreaterThan(rect.height, 0)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
                XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_CARD_OUTPUT"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("loot-branches-\(Int(width)).png"))
            }
        }
    }

    func testNativeLootingChancesStayReadableForRareMobDropsAtCompactWidths() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let source = try XCTUnwrap(guide.recipes)
        let examples = [
            ("zombie", "iron_ingot", "Condition chance without Looting: 2.5%; I: 3.5%; II: 4.5%; III: 5.5%"),
            ("drowned", "copper_ingot", "Condition chance without Looting: 11%; I: 13%; II: 15%; III: 17%"),
            ("rabbit", "rabbit_foot", "Condition chance without Looting: 10%; I: 13%; II: 16%; III: 19%"),
            ("shulker", "shulker_shell", "Condition chance without Looting: 50%; I: 56.25%; II: 62.5%; III: 68.75%"),
        ]
        var drops: [ResourceRecipes.Drop] = []
        for (target, item, expected) in examples {
            let loot = try XCTUnwrap(source.loot(for: "minecraft:" + target, entity: true))
            let drop = try XCTUnwrap(
                loot.drops.first { $0.identifier == "minecraft:" + item && $0.conditions.contains { $0.hasPrefix("Condition chance without Looting:") } })
            XCTAssertTrue(drop.conditions.contains(expected))
            drops.append(drop)
        }
        let loot = ResourceRecipes.Loot(found: true, drops: drops, unresolved: [])
        for width in [CGFloat(304), 416] {
            let host = host(AnyView(ResourceLootCard(.ready(loot), materials: materials, itemName: { guide.entry($0)?.name }, open: { _ in })), width: width)
            await waitForLayout(
                host, when: { self.conditions(host).count == 4 && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true } })
            host.frame.size.height = ceil(host.fittingSize.height)
            await waitForLayout(host)
            let rules = conditions(host)
            for (_, item, expected) in examples { XCTAssertTrue(try XCTUnwrap(rules["minecraft:" + item]).contains(expected)) }
            let targets = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot conditions · ") == true }
            XCTAssertEqual(targets.count, 4)
            for target in targets {
                let rect = target.convert(target.bounds, to: host)
                XCTAssertGreaterThan(rect.width, 0)
                XCTAssertGreaterThan(rect.height, 0)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
                XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_CARD_OUTPUT"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("loot-chances-\(Int(width)).png"))
            }
        }
    }

    func testRepeatedDrawsAndSeparateAmountsForTheSameItemStayReadableAtCompactWidths() async throws {
        let materials = try TestResources.java1211Materials()
        let loot = try ResourceRecipes.loot([
            "pools": [
                [
                    "rolls": ["type": "minecraft:uniform", "min": 1, "max": 3],
                    "entries": [
                        [
                            "type": "minecraft:item", "name": "minecraft:stick",
                            "functions": [["function": "minecraft:set_count", "count": ["type": "minecraft:uniform", "min": 0, "max": 2]]],
                        ]
                    ],
                ],
                [
                    "rolls": 1,
                    "entries": [["type": "minecraft:item", "name": "minecraft:stick", "functions": [["function": "minecraft:set_count", "count": 2]]]],
                ],
            ]
        ])
        XCTAssertEqual(loot.drops.count, 2)
        for width in [CGFloat(304), 416] {
            let host = host(AnyView(ResourceLootCard(.ready(loot), materials: materials, itemName: { _ in "Stick" }, open: { _ in })), width: width)
            await waitForLayout(
                host,
                when: {
                    self.hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot amount · ") == true }.count == 2
                        && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                })
            host.frame.size.height = ceil(host.fittingSize.height)
            await waitForLayout(host)
            let rows = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot amount · ") == true }
            XCTAssertEqual(
                Set(rows.compactMap { $0.accessibilityHelp() }),
                [
                    "Loot amount · minecraft:stick\nBase amount: 0–2\nRolls: 1–3", "Loot amount · minecraft:stick\nBase amount: 2",
                ])
            for target in rows {
                let rect = target.convert(target.bounds, to: host)
                XCTAssertGreaterThan(rect.width, 0)
                XCTAssertGreaterThan(rect.height, 0)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_CARD_OUTPUT"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("loot-rolls-\(Int(width)).png"))
            }
        }
    }

    func testWikiAndReferenceShowTheSameSourceDependentItemDataRulesAtCompactWidths() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let source = try XCTUnwrap(guide.recipes)
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        for (name, entity) in [("stray", true), ("pillager", true), ("beehive", false), ("shulker_box", false)] {
            let id = "minecraft:" + name
            let loot = try XCTUnwrap(source.loot(for: id, entity: entity))
            let expected = loot.drops.filter { !$0.itemDataRules.isEmpty }.map {
                "Loot item data · " + $0.identifier + "\n" + $0.itemDataRules.joined(separator: "\n")
            }.sorted()
            XCTAssertFalse(expected.isEmpty)
            for width in [CGFloat(304), 416] {
                var shown: [[String]] = []
                for reference in [false, true] {
                    let content: AnyView
                    if reference {
                        content = AnyView(
                            ResourceReference(
                                entry: try XCTUnwrap(guide.entry(id)), materials: materials, failed: { XCTFail($0.localizedDescription) },
                                kind: entity ? "entity" : "block", openResource: { _ in }))
                    } else {
                        content = AnyView(
                            WikiResourceFacts(
                                resource: .init(resourceID: id, kind: entity ? .entity : .block), library: library, materials: materials,
                                open: { _ in }, failed: { XCTFail($0) }))
                    }
                    let host = host(content, width: width)
                    await waitForLayout(
                        host,
                        when: {
                            let rules = self.hints(host).compactMap { $0.accessibilityHelp() }.filter { $0.hasPrefix("Loot item data · ") }.sorted()
                            return rules == expected && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                        })
                    host.frame.size.height = ceil(host.fittingSize.height)
                    await waitForLayout(host)
                    let rows = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot item data · ") == true }
                    let rules = rows.compactMap { $0.accessibilityHelp() }.sorted()
                    XCTAssertEqual(rules, expected)
                    shown.append(rules)
                    for row in rows {
                        let rect = row.convert(row.bounds, to: host)
                        XCTAssertGreaterThan(rect.width, 0)
                        XCTAssertGreaterThan(rect.height, 10)
                        XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                        XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
                        XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                        XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
                    }
                    if !reference, let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_ITEM_DATA_OUTPUT"] {
                        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                            to: URL(fileURLWithPath: folder).appendingPathComponent("item-data-\(name)-\(Int(width)).png"))
                    }
                }
                XCTAssertEqual(shown[0], shown[1])
            }
        }
        let unsupported = ResourceRecipes.Loot(
            found: true,
            drops: [.init(identifier: "minecraft:paper", conditions: [], itemDataRules: ["Unknown item data change: minecraft:set_components"])], unresolved: []
        )
        let host = host(AnyView(ResourceLootCard(.ready(unsupported), materials: materials)), width: 304)
        await waitForLayout(host, when: { self.hints(host).contains { $0.accessibilityHelp()?.contains("Unknown item data change") == true } })
        XCTAssertTrue(hints(host).contains { $0.accessibilityHelp()?.contains("Unknown item data change: minecraft:set_components") == true })
    }

    func testWikiAndReferenceShowNativeCaptainSizeFrogAndLightningConditionsAtCompactWidths() async throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let source = try XCTUnwrap(guide.recipes)
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        for name in ["pillager", "slime", "magma_cube", "turtle"] {
            let id = "minecraft:" + name
            let loot = try XCTUnwrap(source.loot(for: id, entity: true))
            let expected = loot.drops.map {
                "Loot conditions · " + $0.identifier + "\n" + ($0.conditions.isEmpty ? "No additional loot condition" : $0.conditions.joined(separator: " · "))
            }.sorted()
            XCTAssertFalse(expected.isEmpty)
            if name == "pillager" { XCTAssertTrue(expected.contains { $0.contains("raid captain without an assigned or nearby raid") }) }
            if name == "slime" { XCTAssertTrue(expected.contains { $0.contains("size = 1 (slimes and magma cubes)") }) }
            if name == "magma_cube" {
                for variant in ["Warm", "Cold", "Temperate"] { XCTAssertTrue(expected.contains { $0.contains("frog variant: " + variant) }) }
            }
            if name == "turtle" { XCTAssertTrue(expected.contains { $0.contains("Damage type tag: Lightning") }) }
            for width in [CGFloat(304), 416] {
                var shown: [[String]] = []
                for reference in [false, true] {
                    let content: AnyView
                    if reference {
                        content = AnyView(
                            ResourceReference(
                                entry: try XCTUnwrap(guide.entry(id)), materials: materials, failed: { XCTFail($0.localizedDescription) },
                                kind: "entity", openResource: { _ in }))
                    } else {
                        content = AnyView(
                            WikiResourceFacts(
                                resource: .init(resourceID: id, kind: .entity), library: library, materials: materials,
                                open: { _ in }, failed: { XCTFail($0) }))
                    }
                    let host = host(content, width: width)
                    await waitForLayout(
                        host,
                        when: {
                            let rules = self.hints(host).compactMap { $0.accessibilityHelp() }.filter { $0.hasPrefix("Loot conditions · ") }.sorted()
                            return rules == expected && !self.hints(host).contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                        })
                    host.frame.size.height = ceil(host.fittingSize.height)
                    await waitForLayout(host)
                    let rows = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Loot conditions · ") == true }
                    let rules = rows.compactMap { $0.accessibilityHelp() }.sorted()
                    XCTAssertEqual(rules, expected)
                    shown.append(rules)
                    for row in rows {
                        let rect = row.convert(row.bounds, to: host)
                        XCTAssertGreaterThan(rect.width, 0)
                        XCTAssertGreaterThan(rect.height, 10)
                        XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
                        XCTAssertLessThanOrEqual(rect.maxX, width + 0.5)
                        XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
                        XCTAssertLessThanOrEqual(rect.maxY, host.bounds.height + 0.5)
                    }
                    if !reference, let folder = ProcessInfo.processInfo.environment["STRUCTURA_LOOT_ENTITY_CONDITIONS_OUTPUT"] {
                        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                            to: URL(fileURLWithPath: folder).appendingPathComponent("entity-conditions-\(name)-\(Int(width)).png"))
                    }
                }
                XCTAssertEqual(shown[0], shown[1])
            }
        }
    }

    func testUnsupportedFunctionsRemainAnExplicitIncompleteResultInTheSharedCard() async throws {
        let loot = try ResourceRecipes.loot([
            "pools": [["entries": [["type": "minecraft:item", "name": "example:raw", "functions": [["function": "example:unknown"]]]]]]
        ])
        XCTAssertTrue(loot.drops.isEmpty)
        XCTAssertFalse(loot.unresolved.isEmpty)
        let host = host(AnyView(ResourceLootCard(.ready(loot))), width: 304)
        await waitForLayout(host, when: { self.hints(host).contains { $0.accessibilityHelp() == "example:unknown · example:raw" } })
        XCTAssertEqual(hints(host).filter { $0.accessibilityHelp()?.contains("example:unknown") == true }.count, 1)
        XCTAssertTrue(conditions(host).isEmpty)
    }

    func testReferenceRefreshesLootWhenRecipeResourcesChangeWithoutChangingTextures() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let entries = [
            ResourceGuide.Entry(id: "minecraft:cow", name: "Cow", kinds: ["entity"], description: "", tags: [], properties: [:]),
            ResourceGuide.Entry(id: "minecraft:beef", name: "Raw Beef", kinds: ["item"], description: "", tags: [], properties: [:]),
            ResourceGuide.Entry(id: "minecraft:cooked_beef", name: "Steak", kinds: ["item"], description: "", tags: [], properties: [:]),
        ]
        func materials(cooked: Bool) throws -> MaterialLibrary {
            let value: [String: Any] = [
                "pools": [
                    [
                        "entries": [
                            [
                                "type": "minecraft:item", "name": "minecraft:beef",
                                "functions": cooked ? [["function": "minecraft:furnace_smelt"]] : [],
                            ]
                        ]
                    ]
                ]
            ]
            let archive = try TestResources.archive([
                ("data/minecraft/loot_table/entities/cow.json", JSONSerialization.data(withJSONObject: value)),
                (
                    "data/minecraft/recipe/cooked_beef.json",
                    Data(#"{"type":"minecraft:smelting","ingredient":{"item":"minecraft:beef"},"result":{"id":"minecraft:cooked_beef"}}"#.utf8)
                ),
            ])
            let url = root.appendingPathComponent(cooked ? "cooked.zip" : "raw.zip")
            try archive.data.write(to: url)
            let guide = ResourceGuide(entries: entries, recipes: ResourceRecipes(archives: [url], paths: []))
            return MaterialLibrary(textures: [], layers: [:], guide: guide)
        }
        let raw = try materials(cooked: false)
        let cooked = try materials(cooked: true)
        XCTAssertEqual(raw.fingerprint, cooked.fingerprint)
        XCTAssertNotEqual(raw.identity, cooked.identity)
        let state = LootReferenceMaterials(raw)
        let host = host(AnyView(LootReferenceHarness(state: state, entry: entries[0])), width: 416)
        await waitForLayout(host, when: { self.conditions(host).keys.contains("minecraft:beef") })
        state.materials = cooked
        await waitForLayout(host, when: { self.conditions(host).keys.contains("minecraft:cooked_beef") })
        XCTAssertEqual(Set(conditions(host).keys), ["minecraft:cooked_beef"])
    }

    func testReferenceItemOpensTheExactWikiTargetAndRejectsAStaleSheetAction() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        session.sheet = .reference
        XCTAssertFalse(session.canChangeEditorMode)
        session.openReferenceResource(.init(resourceID: "minecraft:beef", kind: .item))
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.wiki.entryID, "minecraft:beef")
        XCTAssertEqual(session.wiki.entryKind, "item")
        session.sheet = .issues
        session.openReferenceResource(.init(resourceID: "minecraft:cooked_beef", kind: .item))
        XCTAssertEqual(session.sheet, .issues)
        XCTAssertEqual(session.wiki.entryID, "minecraft:beef")
        let history = await editing.document.history()
        let after = await editing.document.revision
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        session.sheet = nil
        await session.shutdown()
    }

    private func host(_ content: AnyView, width: CGFloat) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light)
                    .frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true).hoverHints()))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 1600)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
    }

    private func conditions(_ view: NSView) -> [String: String] {
        var result: [String: String] = [:]
        for target in hints(view) {
            guard let help = target.accessibilityHelp(), help.hasPrefix("Loot conditions · ") else { continue }
            let lines = help.components(separatedBy: "\n")
            result[String(lines[0].dropFirst("Loot conditions · ".count))] = lines.dropFirst().joined(separator: "\n")
        }
        return result
    }
}

@MainActor @Observable private final class LootReferenceMaterials {
    var materials: MaterialLibrary
    init(_ materials: MaterialLibrary) { self.materials = materials }
}

@MainActor private struct LootReferenceHarness: View {
    let state: LootReferenceMaterials
    let entry: ResourceGuide.Entry
    var body: some View {
        ResourceReference(entry: entry, materials: state.materials, failed: { XCTFail($0.localizedDescription) }, kind: "entity", openResource: { _ in })
    }
}
