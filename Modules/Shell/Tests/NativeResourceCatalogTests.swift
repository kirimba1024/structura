import Analysis
import AppKit
import Assets
import DataUI
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor final class NativeResourceCatalogTests: XCTestCase {
    func testOneCatalogKeepsTheEntireClientOrderAcrossPagesAndKindFilters() throws {
        let materials = try TestResources.java1211Materials()
        let guide = try XCTUnwrap(materials.guide)
        let catalog = try XCTUnwrap(materials.creativeCatalog)
        let kinds: [String?] = [nil, "block", "item"]
        for kind in kinds {
            let available = Set(guide.entries.filter { kind == nil || $0.kinds.contains(kind!) }.map(\.id))
            let native = catalog.search.filter {
                available.contains($0) && (kind != "block" || (catalog.blockItems?[$0] ?? $0) == $0)
            }
            var actual: [String] = []
            let first = ResourceCatalogPage(guide: guide, kind: kind, request: .init(search: "", page: 0), catalog: catalog)
            for page in 0..<first.count {
                let content = ResourceCatalogPage(guide: guide, kind: kind, request: .init(search: "", page: page), catalog: catalog)
                actual += content.entries.map(\.id)
            }
            XCTAssertEqual(Set(actual), available, kind ?? "all")
            XCTAssertEqual(actual.count, available.count)
            XCTAssertEqual(actual.filter { native.contains($0) }, native, kind ?? "all")
        }
    }

    func testModResourcesShareOneCatalogWithoutLosingNamespaceOrderOrFieldKind() throws {
        let catalog = CreativeCatalog(
            version: "fixture",
            tabs: [
                .init(id: "workshop:machines", name: "Machines", icon: "workshop:gear", entries: ["workshop:gear", "minecraft:stone", "workshop:machine"]),
                .init(id: "workshop:materials", name: "Materials", icon: "workshop:stone", entries: ["workshop:machine", "minecraft:stone"]),
            ],
            search: ["workshop:gear", "workshop:machine", "minecraft:stone"])
        let guide = ResourceGuide(entries: [
            .init(id: "minecraft:stone", name: "Stone", kinds: ["block", "item"], description: "", tags: [], properties: [:]),
            .init(id: "workshop:gear", name: "Gear", kinds: ["item"], description: "", tags: [], properties: [:]),
            .init(id: "workshop:machine", name: "Machine", kinds: ["block", "item"], description: "", tags: [], properties: [:]),
            .init(id: "workshop:outside", name: "Outside", kinds: ["block", "item"], description: "", tags: [], properties: [:]),
        ])
        let all = ResourceCatalogPage(guide: guide, kind: nil, request: .init(search: "", page: 0), catalog: catalog)
        XCTAssertEqual(all.entries.map(\.id), ["workshop:gear", "workshop:machine", "minecraft:stone", "workshop:outside"])
        let blocks = ResourceCatalogPage(guide: guide, kind: "block", request: .init(search: "", page: 0), catalog: catalog)
        XCTAssertEqual(blocks.entries.map(\.id), ["workshop:machine", "minecraft:stone", "workshop:outside"])
        let limited = ResourceCatalogPage(
            guide: guide, kind: "item", request: .init(search: "", page: 0), catalog: catalog,
            accepts: { $0.id != "workshop:machine" })
        XCTAssertEqual(limited.entries.map(\.id), ["workshop:gear", "minecraft:stone", "workshop:outside"])
    }

    func testDefaultSpritesUseRealLayersTintEffectPixelsAndNativeBlockItemAliases() throws {
        let materials = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(materials.objects)
        let door = try XCTUnwrap(ResourcePreview.image("minecraft:acacia_door", materials: materials))
        XCTAssertEqual(door.pixels, objects.atlas.icon("item/acacia_door")?.pixels)
        let effect = try XCTUnwrap(
            ResourcePreview.catalog("minecraft:strength", kind: "effect", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        XCTAssertEqual(effect.pixels, objects.atlas.icon("mob_effect/strength")?.pixels)
        let wall = try XCTUnwrap(ResourcePreview.image("minecraft:oak_wall_sign", materials: materials))
        XCTAssertEqual(wall.pixels, try ResourcePreview.image("minecraft:oak_sign", materials: materials)?.pixels)
        let pig = try XCTUnwrap(ResourcePreview.image("minecraft:pig_spawn_egg", materials: materials))
        let cow = try XCTUnwrap(ResourcePreview.image("minecraft:cow_spawn_egg", materials: materials))
        XCTAssertNotEqual(pig.pixels, cow.pixels)
        let base = try XCTUnwrap(objects.atlas.icon("item/spawn_egg"))
        let overlay = try XCTUnwrap(objects.atlas.icon("item/spawn_egg_overlay"))
        let index = try XCTUnwrap(stride(from: 0, to: base.pixels.count, by: 4).first { base.pixels[$0 + 3] == 255 && overlay.pixels[$0 + 3] == 0 })
        let tint: [Float] = [Float(0xf0), Float(0xa5), Float(0xa2)]
        for c in 0..<3 { XCTAssertEqual(Float(pig.pixels[index + c]), Float(base.pixels[index + c]) * tint[c] / 255, accuracy: 1) }
        XCTAssertNil(try ResourcePreview.image("workshop:acacia_door", materials: materials))
        XCTAssertNil(try ResourcePreview.catalog("workshop:strength", kind: "effect", materials: materials, dataVersion: MinecraftTarget.dataVersion))
    }

    func testNativeGuiModelsFillTheIconAndRenderTheRepresentativeResourceMatrix() throws {
        let materials = try TestResources.java1211Materials()
        let values = [
            "stone", "grass_block", "glass", "oak_stairs", "oak_slab", "oak_fence", "acacia_door", "acacia_sapling", "chest", "white_bed", "pig_spawn_egg",
            "cow_spawn_egg", "potion", "leather_chestplate", "clock", "compass", "apple", "diamond_pickaxe", "sheep", "ghast", "player_head", "strength",
            "heavy_core",
        ]
        var icons: [(String, RasterImage)] = []
        for name in values {
            let image = try XCTUnwrap(
                ResourcePreview.catalog(
                    "minecraft:" + name, kind: name == "strength" ? "effect" : nil, materials: materials, dataVersion: MinecraftTarget.dataVersion), name)
            XCTAssertTrue(stride(from: 3, to: image.pixels.count, by: 4).contains { image.pixels[$0] > 0 }, name)
            XCTAssertLessThanOrEqual(image.width, 128)
            XCTAssertLessThanOrEqual(image.height, 128)
            icons.append((name, image))
        }
        let stone = try XCTUnwrap(icons.first { $0.0 == "stone" }?.1)
        let columns = (0..<stone.width).filter { x in (0..<stone.height).contains { y in stone.pixels[(x + y * stone.width) * 4 + 3] > 0 } }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(columns.last) - XCTUnwrap(columns.first) + 1, 24)
        for (name, minimum) in [("chest", 18), ("player_head", 12)] {
            let image = try XCTUnwrap(icons.first { $0.0 == name }?.1)
            let occupied = (0..<image.width).filter { x in (0..<image.height).contains { y in image.pixels[(x + y * image.width) * 4 + 3] > 0 } }
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(occupied.last) - XCTUnwrap(occupied.first) + 1, minimum, name)
            XCTAssertGreaterThan(try XCTUnwrap(occupied.first), 0, name + " must not be clipped at the edge")
        }
        let head = try XCTUnwrap(icons.first { $0.0 == "player_head" }?.1)
        let showsEyes = stride(from: 0, to: head.pixels.count, by: 4).contains { index -> Bool in
            let red = Int(head.pixels[index])
            let green = Int(head.pixels[index + 1])
            let blue = Int(head.pixels[index + 2])
            return blue > red * 3 / 2 && blue > green * 3 / 2 && head.pixels[index + 3] > 0
        }
        XCTAssertTrue(showsEyes, "The default player head must show the face and eyes")
        let names = Dictionary(uniqueKeysWithValues: (materials.guide?.entries ?? []).map { ($0.id, $0.name) })
        try gallery(icons, names: names)
    }

    func testBrowserShowsOnlyFourKindsAboveOneNamedGridAt304And416Points() async throws {
        let materials = try TestResources.java1211Materials()
        let browser = ResourceBrowserSession(materials: materials, kind: nil, waitForSearch: {})
        browser.search = "allay_spawn_egg"
        await browser.update()
        XCTAssertEqual(browser.content?.choices.first?.identifier, "minecraft:allay_spawn_egg")
        XCTAssertNotNil(browser.images["minecraft:allay_spawn_egg"])
        for width in [304, 416] {
            let host = NSHostingView(
                rootView: ResourceBrowser(
                    browser: browser, selected: "", showsHeader: false, embedded: true, showsNames: true, allows3DPreviews: false,
                    types: [.block, .item, .entity, .worldEffect], typeSelection: .constant(.item), choose: { _ in }
                ).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: width, height: 650)
            await waitForLayout(host)
            func hints(_ view: NSView) -> [HoverHintTarget] {
                (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
            }
            let targets = hints(host)
            let kinds = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Resource type\n") == true })
            for title in ["Blocks", "Items", "Creatures", "World effects"] {
                XCTAssertTrue(kinds.accessibilityHelp()?.contains(title) == true, title)
            }
            XCTAssertLessThanOrEqual(kinds.convert(kinds.bounds, to: host).maxX, CGFloat(width))
            XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("All categories\n") == true })
            for tab in materials.creativeCatalog?.tabs ?? [] {
                XCTAssertFalse(targets.contains { $0.accessibilityLabel() == tab.name }, tab.name)
            }
            let search = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Search resources\n") == true })
            XCTAssertLessThanOrEqual(search.convert(search.bounds, to: host).maxY, 80)
            try snapshot(host, name: "catalog-four-kinds-\(width)")
        }
        browser.search = "ghast"
        await browser.update()
        XCTAssertEqual(browser.content?.entries.first?.id, "minecraft:ghast")
    }

    private func gallery(_ icons: [(String, RasterImage)], names: [String: String]) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let columns = 4
        let gap: CGFloat = 4
        let margin: CGFloat = 8
        let cell = CGSize(width: 148, height: 36)
        let rows = (icons.count + columns - 1) / columns
        let size = CGSize(
            width: margin * 2 + CGFloat(columns) * cell.width + CGFloat(columns - 1) * gap,
            height: margin * 2 + CGFloat(rows) * cell.height + CGFloat(rows - 1) * gap)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black, .paragraphStyle: paragraph]
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor(calibratedRed: 0.94, green: 0.93, blue: 0.85, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            NSGraphicsContext.current?.imageInterpolation = .none
            for (index, value) in icons.enumerated() {
                let x = margin + CGFloat(index % columns) * (cell.width + gap)
                let y = size.height - margin - CGFloat(index / columns + 1) * cell.height - CGFloat(index / columns) * gap
                let bounds = CGRect(x: x, y: y, width: cell.width, height: cell.height)
                NSColor(calibratedRed: 0.98, green: 0.97, blue: 0.9, alpha: 1).setFill()
                bounds.fill()
                NSColor(calibratedRed: 0.5, green: 0.56, blue: 0.45, alpha: 1).setStroke()
                bounds.insetBy(dx: 0.5, dy: 0.5).frame()
                let image = try XCTUnwrap(PixelImage.rgba(Data(value.1.pixels), width: value.1.width, height: value.1.height))
                NSImage(cgImage: image, size: CGSize(width: value.1.width, height: value.1.height)).draw(in: CGRect(x: x + 2, y: y + 2, width: 32, height: 32))
                let name = (names["minecraft:" + value.0] ?? value.0.replacingOccurrences(of: "_", with: " ")) as NSString
                let textWidth = cell.width - 40
                let textHeight = min(
                    30, ceil(name.boundingRect(with: CGSize(width: textWidth, height: 30), options: .usesLineFragmentOrigin, attributes: attributes).height))
                name.draw(in: CGRect(x: x + 38, y: y + (cell.height - textHeight) / 2, width: textWidth, height: textHeight), withAttributes: attributes)
            }
            NSGraphicsContext.restoreGraphicsState()
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("native-icon-matrix-\(scale)x.png"))
        }
    }

    private func snapshot(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"],
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
