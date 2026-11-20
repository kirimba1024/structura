import Assets
import TestSupport
import XCTest

final class ResourceRecipesTests: XCTestCase {
    func testInstalledClientProvidesRealTorchRecipesAndConditionalStoneDrops() throws {
        let guide = try XCTUnwrap(TestResources.materials().guide)
        let source = try XCTUnwrap(guide.recipes)
        let recipes = try source.recipes(for: "minecraft:torch")
        XCTAssertFalse(recipes.isEmpty)
        XCTAssertTrue(recipes.allSatisfy { $0.result == "minecraft:torch" && $0.count == 4 })
        XCTAssertTrue(recipes.flatMap { $0.grid.compactMap { $0?.alternatives }.flatMap { $0 } }.contains("minecraft:stick"))
        let drops = try source.drops(for: "minecraft:stone", entity: false)
        XCTAssertTrue(drops.contains("minecraft:stone"))
        XCTAssertTrue(drops.contains("minecraft:cobblestone"))
        XCTAssertEqual(try source.recipes(for: "minecraft:torch").map(\.id), recipes.map(\.id))
        XCTAssertEqual(try source.drops(for: "minecraft:stone", entity: false), drops)
        for id in ["minecraft:torch", "minecraft:dirt", "minecraft:axolotl"] {
            let entry = try XCTUnwrap(guide.entry(id), id)
            XCTAssertFalse(entry.summary.isEmpty, id)
        }
        XCTAssertTrue(guide.entry("dirt")?.description.lowercased().contains("grass") == true)
        XCTAssertTrue(guide.entry("axolotl")?.facts.contains { $0.title == "Food" } == true)
    }
    func testPossibleDropsIncludeConditionalAlternativesWithoutPromisingAQuantity() throws {
        let data = Data(
            #"{"pools":[{"entries":[{"type":"minecraft:alternatives","children":[{"type":"minecraft:item","name":"minecraft:stone"},{"type":"minecraft:item","name":"minecraft:cobblestone"}]}]},{"entries":[{"type":"minecraft:item","name":"minecraft:stone"},{"type":"minecraft:loot_table","name":"minecraft:other"}]}]}"#
                .utf8)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(try ResourceRecipes.drops(root), ["minecraft:cobblestone", "minecraft:stone"])
        XCTAssertThrowsError(try ResourceRecipes.drops(root, check: { throw CancellationError() }))
    }
    func testLootKeepsPoolAndAlternativeConditionsAndUnresolvedReferences() throws {
        let root: [String: Any] = [
            "pools": [
                [
                    "conditions": [["condition": "minecraft:killed_by_player"]],
                    "entries": [
                        [
                            "type": "minecraft:alternatives",
                            "children": [
                                [
                                    "type": "minecraft:item", "name": "minecraft:stone",
                                    "conditions": [["condition": "minecraft:match_tool", "predicate": ["items": ["minecraft:shears"]]]],
                                ],
                                ["type": "minecraft:item", "name": "minecraft:cobblestone"],
                                ["type": "minecraft:loot_table", "name": "minecraft:other"],
                            ],
                        ]
                    ],
                ]
            ]
        ]
        let loot = try ResourceRecipes.loot(root)
        XCTAssertTrue(loot.found)
        XCTAssertEqual(loot.drops.map(\.identifier), ["minecraft:stone", "minecraft:cobblestone"])
        XCTAssertTrue(loot.drops[0].conditions.contains("Killed by a player"))
        XCTAssertTrue(loot.drops[0].conditions.contains("Tool: Shears"))
        XCTAssertTrue(loot.drops[1].conditions.contains("Earlier alternatives did not match"))
        XCTAssertFalse(loot.unresolved.isEmpty)
        XCTAssertTrue(try ResourceRecipes.loot(["pools": []]).drops.isEmpty)
        XCTAssertTrue(try ResourceRecipes.loot([:]).drops.isEmpty)
        XCTAssertThrowsError(try ResourceRecipes.loot(["pools": "broken"]))
        XCTAssertThrowsError(try ResourceRecipes.loot(root, check: { throw CancellationError() }))
    }

    func testLocalMissingLootIsUnknownAndEntityDropsRetainTheirConditions() throws {
        let source = try XCTUnwrap(TestResources.materials().guide?.recipes)
        let cow = try XCTUnwrap(source.loot(for: "minecraft:cow", entity: true))
        XCTAssertTrue(cow.found)
        XCTAssertTrue(cow.drops.contains { $0.identifier == "minecraft:beef" })
        let unknown = try XCTUnwrap(source.loot(for: "example:missing", entity: true))
        XCTAssertFalse(unknown.found)
        XCTAssertTrue(unknown.drops.isEmpty)
    }

    func testShapedRecipePreservesIngredientPositionsAlternativesAndOutputCount() throws {
        let data = Data(
            #"{"type":"minecraft:crafting_shaped","pattern":["C","S"],"key":{"C":[{"item":"minecraft:coal"},{"item":"minecraft:charcoal"}],"S":{"item":"minecraft:stick"}},"result":{"id":"minecraft:torch","count":4}}"#
                .utf8)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let recipe = try XCTUnwrap(ResourceRecipes.recipe(root, id: "torch"))
        XCTAssertEqual(recipe.grid.count, 9)
        XCTAssertEqual(recipe.grid[0]?.alternatives, ["minecraft:coal", "minecraft:charcoal"])
        XCTAssertEqual(recipe.grid[3]?.identifier, "minecraft:stick")
        XCTAssertNil(recipe.grid[1])
        XCTAssertNil(recipe.grid[8])
        XCTAssertEqual(recipe.result, "minecraft:torch")
        XCTAssertEqual(recipe.count, 4)
    }

    func testProcessingAndTaggedRecipesKeepTheirSourceMeaningAndRejectBrokenGrids() throws {
        let recipe = try XCTUnwrap(
            ResourceRecipes.recipe(
                [
                    "type": "minecraft:smelting", "ingredient": ["tag": "minecraft:logs"], "result": "minecraft:charcoal", "cookingtime": 200,
                ], id: "charcoal"))
        XCTAssertEqual(recipe.grid[0]?.identifier, "#minecraft:logs")
        XCTAssertEqual(recipe.ticks, 200)
        XCTAssertEqual(recipe.count, 1)
        XCTAssertThrowsError(
            try ResourceRecipes.recipe(
                [
                    "type": "minecraft:crafting_shaped", "pattern": ["XXXX"], "key": ["X": "minecraft:dirt"], "result": "minecraft:dirt",
                ], id: "bad"))
        XCTAssertNil(try ResourceRecipes.recipe(["type": "minecraft:crafting_special_mapcloning"], id: "special"))
    }
}
