import AppKit
import Assets
import Concurrency
import DataUI
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@MainActor final class ResourceRecipePresentationTests: XCTestCase {
    func testReferenceRecipesKeepEveryIngredientAndInternalHoleWithoutOuterEmptyRows() async throws {
        var heights: [String: CGFloat] = [:]
        let cases: [(String, [String: Any], Int)] = [
            ("single", ["type": "minecraft:smelting", "ingredient": ["item": "minecraft:beef"], "result": "minecraft:cooked_beef", "cookingtime": 200], 1),
            (
                "torch",
                shaped(
                    ["C", "S"], key: ["C": [["item": "minecraft:coal"], ["item": "minecraft:charcoal"]], "S": ["item": "minecraft:stick"]],
                    result: "minecraft:torch", count: 4), 2
            ),
            ("offset", shaped(["   ", " C ", " S "], key: ["C": ["item": "minecraft:coal"], "S": ["item": "minecraft:stick"]], result: "minecraft:torch"), 2),
            ("square", shaped(["PP", "PP"], key: ["P": ["item": "minecraft:oak_planks"]], result: "minecraft:crafting_table"), 4),
            ("hollow", shaped(["SSS", "S S", "SSS"], key: ["S": ["item": "minecraft:cobblestone"]], result: "minecraft:furnace"), 8),
            (
                "shapeless",
                [
                    "type": "minecraft:crafting_shapeless", "ingredients": Array(repeating: ["item": "minecraft:red_dye"], count: 5),
                    "result": "minecraft:red_dye",
                ], 5
            ),
            ("tag", ["type": "minecraft:smelting", "ingredient": ["tag": "minecraft:logs"], "result": "minecraft:charcoal"], 1),
        ]
        for (id, root, count) in cases {
            let recipe = try XCTUnwrap(ResourceRecipes.recipe(root, id: id))
            let view = host(recipe)
            await waitForLayout(view)
            view.frame.size = view.fittingSize
            heights[id] = view.fittingSize.height
            let ingredients = hints(view).filter { $0.accessibilityHelp()?.hasPrefix("Ingredient · ") == true }
            XCTAssertEqual(ingredients.count, count, id)
            XCTAssertEqual(
                ingredients.compactMap { $0.accessibilityHelp()?.components(separatedBy: "\n").last }.sorted(),
                recipe.grid.compactMap { $0?.alternatives.joined(separator: " or ") }.sorted(), id)
            let result = try XCTUnwrap(hints(view).first { $0.accessibilityHelp()?.hasSuffix("\nRecipe result.") == true })
            for target in ingredients + [result] {
                let rect = target.convert(target.bounds, to: view)
                XCTAssertEqual(rect.width, 32, accuracy: 0.5, id)
                XCTAssertEqual(rect.height, 32, accuracy: 0.5, id)
                XCTAssertGreaterThanOrEqual(rect.minX, 0, id)
                XCTAssertLessThanOrEqual(rect.maxX, 288.5, id)
                XCTAssertGreaterThanOrEqual(rect.minY, 0, id)
                XCTAssertLessThanOrEqual(rect.maxY, view.bounds.height + 0.5, id)
            }
            if id == "torch" {
                XCTAssertTrue(ingredients.contains { $0.accessibilityHelp()?.contains("minecraft:coal or minecraft:charcoal") == true })
                XCTAssertTrue(result.accessibilityHelp()?.contains("×4") == true)
            }
            if id == "hollow" {
                let rows = Dictionary(grouping: ingredients) { Int($0.convert($0.bounds, to: view).midY.rounded()) }
                XCTAssertEqual(rows.keys.sorted().map { rows[$0]!.count }, [3, 2, 3])
            }
            if id == "tag" { XCTAssertTrue(ingredients[0].accessibilityHelp()?.contains("#minecraft:logs") == true) }
            if id == "single" {
                let time = try XCTUnwrap(hints(view).first { $0.accessibilityHelp()?.hasPrefix("Processing time\n") == true })
                let title = try XCTUnwrap(hints(view).first { $0.accessibilityHelp()?.hasPrefix("Recipe from installed") == true })
                let inputRect = ingredients[0].convert(ingredients[0].bounds, to: view)
                let resultRect = result.convert(result.bounds, to: view)
                let timeRect = time.convert(time.bounds, to: view)
                let titleRect = title.convert(title.bounds, to: view)
                XCTAssertGreaterThan(timeRect.minX, inputRect.maxX)
                XCTAssertLessThan(timeRect.maxX, resultRect.minX)
                XCTAssertLessThanOrEqual(timeRect.maxY, inputRect.midY + 1)
                XCTAssertEqual(titleRect.midX, (inputRect.minX + resultRect.maxX) / 2, accuracy: 0.5)
            }
        }
        XCTAssertEqual(try XCTUnwrap(heights["torch"]) - XCTUnwrap(heights["single"]), 36, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["offset"]), try XCTUnwrap(heights["torch"]), accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["square"]), try XCTUnwrap(heights["torch"]), accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["shapeless"]), try XCTUnwrap(heights["torch"]), accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["hollow"]) - XCTUnwrap(heights["square"]), 36, accuracy: 1)
    }

    func testNativeReferenceRecipesMatchWikiDensityAtBothRasterScales() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        for id in ["cooked_beef", "stick", "crafting_table", "furnace"] {
            let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:" + id, kind: .item)))
            let recipe = try XCTUnwrap(page.recipes.first { $0.recipeRef == "minecraft:" + id || $0.recipeRef == "minecraft:cooked_beef_from_smelting" })
            let source = try XCTUnwrap(materials.guide?.recipes)
            let loaded = try await WorkPool.inventory.run { try source.recipes(for: "minecraft:" + id) }
            let reference = try XCTUnwrap(loaded.first { $0.id.hasSuffix("/" + recipe.recipeRef.replacingOccurrences(of: "minecraft:", with: "") + ".json") })
            let legacy = host(reference, materials: materials)
            let wiki = NSHostingView(
                rootView: WikiRecipeView(recipe: recipe, library: library, materials: materials, openResource: { _ in })
                    .frame(width: 288).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).hoverHints())
            wiki.frame.size = wiki.fittingSize
            for view in [legacy as NSView, wiki as NSView] {
                await waitForLayout(
                    view,
                    when: {
                        let hints = self.hints(view)
                        return WorkPool.inventory.outstanding == 0 && !hints.isEmpty
                            && !hints.contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                    })
            }
            legacy.frame.size = legacy.fittingSize
            wiki.frame.size = wiki.fittingSize
            XCTAssertEqual(legacy.fittingSize.height, wiki.fittingSize.height, accuracy: 1, id)
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    for (name, view) in [("reference", legacy as NSView), ("wiki", wiki as NSView)] {
                        let bitmap = try XCTUnwrap(
                            NSBitmapImageRep(
                                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                bitsPerPixel: 0))
                        bitmap.size = view.bounds.size
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                            to: URL(fileURLWithPath: folder).appendingPathComponent("recipe-\(name)-\(id)-\(scale)x.png"))
                    }
                }
            }
        }
    }

    private func host(_ recipe: ResourceRecipes.Recipe, materials: MaterialLibrary? = nil) -> NSHostingView<AnyView> {
        let entry = ResourceGuide.Entry(id: recipe.result, name: recipe.result, kinds: ["item"], description: "", tags: [], properties: [:])
        let view = NSHostingView(
            rootView: AnyView(
                ResourceGuideCard(entry: entry, showsSummary: false, recipes: [recipe], materials: materials, showsLinks: false, showsBlockStates: false)
                    .frame(width: 288).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).hoverHints()))
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        if let target = view as? HoverHintTarget { return [target] }
        return view.subviews.flatMap(hints)
    }

    private func shaped(_ pattern: [String], key: [String: Any], result: String, count: Int = 1) -> [String: Any] {
        ["type": "minecraft:crafting_shaped", "pattern": pattern, "key": key, "result": ["id": result, "count": count]]
    }
}
