import AppKit
import Assets
import Concurrency
import DataUI
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class ResourceRecipePresentationTests: XCTestCase {
    func testWikiRecipesKeepIngredientsAndResultAtBothRasterScales() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        for (id, count) in [("cooked_beef", 1), ("stick", 2), ("crafting_table", 4), ("furnace", 8)] {
            let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:" + id, kind: .item)))
            let recipe = try XCTUnwrap(page.recipes.first { $0.recipeRef == "minecraft:" + id || $0.recipeRef == "minecraft:cooked_beef_from_smelting" })
            let view = NSHostingView(
                rootView: WikiRecipeView(recipe: recipe, library: library, materials: materials, openResource: { _ in })
                    .frame(width: 288).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper).hoverHints())
            view.frame.size = view.fittingSize
            await waitForLayout(
                view,
                when: {
                    let targets = self.hints(view)
                    return WorkPool.inventory.outstanding == 0 && !targets.isEmpty
                        && !targets.contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
                })
            view.frame.size = view.fittingSize
            let items = hints(view).filter {
                $0.accessibilityHelp()?.hasSuffix("\nOpen local reference.") == true
                    || $0.accessibilityHelp()?.contains("\nChoose from ") == true
            }
            XCTAssertEqual(items.count, count + 1, id)
            XCTAssertEqual(view.fittingSize.width, 288, accuracy: 1, id)
            XCTAssertLessThanOrEqual(view.fittingSize.height, 180, id)
            for target in items {
                let rect = target.convert(target.bounds, to: view)
                XCTAssertGreaterThan(rect.width, 0, id)
                XCTAssertGreaterThan(rect.height, 0, id)
                XCTAssertGreaterThanOrEqual(rect.minX, -0.5, id)
                XCTAssertLessThanOrEqual(rect.maxX, 288.5, id)
            }
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1, 2] {
                    let bitmap = try XCTUnwrap(
                        NSBitmapImageRep(
                            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                    bitmap.size = view.bounds.size
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("recipe-wiki-\(id)-\(scale)x.png"))
                }
            }
        }
    }

    func testIngredientSelectionKeepsTheMenuUntilReadingTheExactLocalArticle() async throws {
        let wiki = WikiSession()
        let pickaxe = WikiSchema.Resource(resourceID: "minecraft:wooden_pickaxe", kind: .item)
        let birch = WikiSchema.Resource(resourceID: "minecraft:birch_planks", kind: .item)
        let stick = WikiSchema.Resource(resourceID: "minecraft:stick", kind: .item)
        wiki.open(pickaxe)
        await wiki.load(materials: nil)
        let library = try XCTUnwrap(wiki.library)
        let recipe = try XCTUnwrap(wiki.article?.recipes.first { $0.recipeRef == pickaxe.resourceID })
        let ingredients = recipe.slots.map { library.ingredients($0) }
        let planks = try XCTUnwrap(ingredients.first { $0.contains(birch.resourceID) && $0.contains("minecraft:oak_planks") })
        var choice = WikiIngredientChoice()
        XCTAssertNil(choice.activate(planks))
        XCTAssertTrue(choice.showsAlternatives)
        choice.choose(birch.resourceID)
        XCTAssertTrue(choice.showsAlternatives)
        XCTAssertEqual(choice.selected, birch.resourceID)
        let selected = choice.read(fallback: "minecraft:oak_planks")
        XCTAssertFalse(choice.showsAlternatives)
        XCTAssertEqual(selected, birch)
        wiki.open(selected)
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.resource, birch)
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.resource, pickaxe)
        XCTAssertTrue(wiki.article?.recipes.contains { $0.recipeRef == recipe.recipeRef } == true)

        var single = WikiIngredientChoice()
        let only = try XCTUnwrap(ingredients.first { $0 == [stick.resourceID] })
        let direct = try XCTUnwrap(single.activate(only))
        XCTAssertFalse(single.showsAlternatives)
        XCTAssertEqual(direct, stick)
        wiki.open(direct)
        await wiki.load(materials: nil)
        XCTAssertEqual(wiki.article?.resource, stick)
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
    }
}
