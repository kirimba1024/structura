import Analysis
import AppKit
import Assets
import Concurrency
import DataUI
import Formats
import ImageIO
import Minecraft
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class ResourceIconPixelTests: XCTestCase {
    func testSteakKeepsTheClientPixelsAndSharpSixPointTexelsAtBothScales() async throws {
        let materials = try TestResources.java1211Materials()
        let archive = try ZipArchive(url: MinecraftClient.jar("1.21.1"))
        let data = try XCTUnwrap(archive.read("assets/minecraft/textures/item/cooked_beef.png"))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let native = try XCTUnwrap(
            ResourcePreview.catalog("minecraft:cooked_beef", kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        XCTAssertEqual(native.width, 16)
        XCTAssertEqual(native.height, 16)
        XCTAssertEqual(native.pixels, Array(try XCTUnwrap(TexturePixel.rgba(image))))
        let ready = try XCTUnwrap(PixelImage.rgba(Data(native.pixels), width: native.width, height: native.height))
        for offset in [CGFloat(0), 0.125, 0.5] {
            let view = NSHostingView(
                rootView: CatalogThumbnail(image: ready, name: "Steak", kind: "item", identifier: "minecraft:cooked_beef")
                    .frame(width: 96, height: 96).padding(.top, offset).background(Color.white))
            view.frame = CGRect(x: 0, y: 0, width: 96, height: 97)
            await waitForLayout(view)
            for scale in [1, 2] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: 96 * scale, pixelsHigh: 97 * scale,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = view.bounds.size
                view.cacheDisplay(in: view.bounds, to: bitmap)
                var colors = Set<[UInt8]>()
                let pixels = try XCTUnwrap(bitmap.bitmapData)
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        let i = y * bitmap.bytesPerRow + x * 4
                        if pixels[i + 3] != 0 { colors.insert(Array(UnsafeBufferPointer(start: pixels + i, count: 4))) }
                    }
                }
                XCTAssertEqual(colors.count, 10, "Extra blended colors at scale \(scale), offset \(offset)")
                var mismatches = 0
                for y in 0..<96 * scale {
                    for x in 0..<96 * scale {
                        let sourceIndex = ((y / (6 * scale)) * 16 + x / (6 * scale)) * 4
                        let destinationIndex = (y + scale) * bitmap.bytesPerRow + x * 4
                        for channel in 0..<4 {
                            let expected = native.pixels[sourceIndex + 3] == 0 ? 255 : native.pixels[sourceIndex + channel]
                            if pixels[destinationIndex + channel] != expected { mismatches += 1 }
                        }
                    }
                }
                XCTAssertEqual(mismatches, 0, "Changed source texels at scale \(scale), offset \(offset)")
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: folder).appendingPathComponent("steak-pixels-\(offset)-\(scale)x.png"))
                }
            }
        }
    }

    func testRecipeReferencesKeepNativeColorsAndTypedBackNavigation() async throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        let wiki = WikiSession()
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let openResource: (WikiSchema.Resource) -> Void = { wiki.open($0) }
        defer { host.rootView = AnyView(EmptyView()) }
        await wiki.load(materials: materials)
        wiki.open(.init(resourceID: "minecraft:cooked_beef", kind: .item))
        await wiki.load(materials: materials)
        wiki.scrollOffset = 87
        let recipe = try XCTUnwrap(wiki.article?.recipes.first)
        host.rootView = AnyView(
            WikiRecipeView(recipe: recipe, library: library, materials: materials, openResource: openResource)
                .padding(8).frame(width: 304).foregroundStyle(Appearance.ink).background(Appearance.paper).hoverHints())
        host.frame.size = host.fittingSize
        await waitForLayout(
            host,
            when: {
                let targets = self.hints(host)
                return WorkPool.inventory.outstanding == 0
                    && targets.contains { $0.accessibilityHelp() == "Raw Beef\nOpen local reference." }
                    && targets.contains { $0.accessibilityHelp() == "Steak ×1\nOpen local reference." }
                    && !targets.contains { $0.accessibilityHelp()?.contains("Type symbol.") == true }
            })
        let beef = try XCTUnwrap(ResourcePreview.catalog("minecraft:beef", kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        let expected = Set(stride(from: 0, to: beef.pixels.count, by: 4).filter { beef.pixels[$0 + 3] == 255 }.map { Array(beef.pixels[$0..<$0 + 3]) })
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let bytes = try XCTUnwrap(bitmap.bitmapData)
            var actual = Set<[UInt8]>()
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let index = y * bitmap.bytesPerRow + x * 4
                    actual.insert(Array(UnsafeBufferPointer(start: bytes + index, count: 3)))
                }
            }
            XCTAssertTrue(expected.isSubset(of: actual), "The ingredient lost its native colors at scale \(scale)")
        }
        XCTAssertTrue(hints(host).contains { $0.accessibilityHelp() == "Raw Beef\nOpen local reference." })
        XCTAssertTrue(hints(host).contains { $0.accessibilityHelp() == "Steak ×1\nOpen local reference." })
        openResource(.init(resourceID: try XCTUnwrap(library.ingredients(XCTUnwrap(recipe.slots.first)).first), kind: .item))
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource, .init(resourceID: "minecraft:beef", kind: .item))
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource, .init(resourceID: "minecraft:cooked_beef", kind: .item))
        XCTAssertEqual(wiki.scrollOffset, 87)
        wiki.open(.init(resourceID: "minecraft:oak_planks", kind: .block))
        await wiki.load(materials: materials)
        wiki.scrollOffset = 39
        let planks = try XCTUnwrap(wiki.article?.recipes.first)
        host.rootView = AnyView(
            WikiRecipeView(recipe: planks, library: library, materials: materials, openResource: openResource)
                .padding(8).frame(width: 304).hoverHints())
        host.frame.size = host.fittingSize
        await waitForLayout(host)
        openResource(.init(resourceID: try XCTUnwrap(planks.result?.resourceID), kind: .item))
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource, .init(resourceID: "minecraft:oak_planks", kind: .item))
        XCTAssertTrue(wiki.goBack())
        await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource, .init(resourceID: "minecraft:oak_planks", kind: .block))
        XCTAssertEqual(wiki.scrollOffset, 39)
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints) }

    func testCompactRecipeShapesPreserveEveryIngredientAndTheirEmptyInternalSlots() async throws {
        let library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1"))
        var heights: [String: CGFloat] = [:]
        for id in ["oak_planks", "stick", "crafting_table", "furnace", "purple_dye"] {
            let page = try XCTUnwrap(library.page(resource: .init(resourceID: "minecraft:" + id, kind: .item)))
            let recipe = try XCTUnwrap(page.recipes.first { $0.recipeRef == "minecraft:" + id })
            let view = NSHostingView(
                rootView: WikiRecipeView(recipe: recipe, library: library, materials: nil, openResource: { _ in })
                    .frame(width: 288).foregroundStyle(Appearance.ink).hoverHints())
            view.frame.size = view.fittingSize
            await waitForLayout(view)
            heights[id] = view.fittingSize.height
            let expected = try recipe.slots.map { slot in
                let identifier = try XCTUnwrap(library.ingredients(slot).first)
                return try XCTUnwrap(library.manifest.record(.init(resourceID: identifier, kind: .item))).name
            }
            let targets = hints(view).filter {
                guard let help = $0.accessibilityHelp() else { return false }
                return (help.contains("\nOpen local reference.") || help.contains("\nChoose from ")) && !help.contains(" ×")
            }
            XCTAssertEqual(targets.compactMap { $0.accessibilityHelp()?.components(separatedBy: "\n").first }.sorted(), expected.sorted(), id)
            for target in targets {
                let rect = target.convert(target.bounds, to: view)
                XCTAssertEqual(rect.width, 32, accuracy: 0.5, id)
                XCTAssertEqual(rect.height, 32, accuracy: 0.5, id)
                XCTAssertGreaterThanOrEqual(rect.minX, 0, id)
                XCTAssertLessThanOrEqual(rect.maxX, 288.5, id)
            }
        }
        XCTAssertEqual(try XCTUnwrap(heights["stick"]) - XCTUnwrap(heights["oak_planks"]), 36, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["crafting_table"]), try XCTUnwrap(heights["stick"]), accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["furnace"]) - XCTUnwrap(heights["crafting_table"]), 36, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(heights["purple_dye"]), try XCTUnwrap(heights["oak_planks"]), accuracy: 1)
    }

    func testSmallResourceSlotsUseTheirAreaWithoutBlendingTheNativePalette() throws {
        let materials = try TestResources.java1211Materials()
        let native = try XCTUnwrap(ResourcePreview.catalog("minecraft:beef", kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        let image = try XCTUnwrap(PixelImage.rgba(Data(native.pixels), width: native.width, height: native.height))
        let palette = Set(stride(from: 0, to: native.pixels.count, by: 4).filter { native.pixels[$0 + 3] == 255 }.map { Array(native.pixels[$0..<$0 + 3]) })
        let opaque = stride(from: 0, to: native.pixels.count, by: 4).filter { native.pixels[$0 + 3] == 255 }.count
        let view = NSHostingView(rootView: PixelArtImage(image).frame(width: 26, height: 26).background(Color.white))
        view.frame = CGRect(x: 0, y: 0, width: 26, height: 26)
        view.layoutSubtreeIfNeeded()
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 26 * scale, pixelsHigh: 26 * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let pixels = try XCTUnwrap(bitmap.bitmapData)
            var matched = 0
            var colors = Set<[UInt8]>()
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let rgb = Array(UnsafeBufferPointer(start: pixels + y * bitmap.bytesPerRow + x * 4, count: 3))
                    colors.insert(rgb)
                    if palette.contains(rgb) { matched += 1 }
                }
            }
            XCTAssertTrue(palette.isSubset(of: colors))
            XCTAssertLessThanOrEqual(colors.count, palette.count + 1)
            XCTAssertGreaterThan(matched, Int(Double(opaque) * 1.8) * scale * scale)
        }
    }
}
