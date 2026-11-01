import AppKit
import Assets
import Concurrency
import DataUI
import Formats
import ImageIO
import PixelUI
import SwiftUI
import TestSupport
import XCTest
@testable import Shell

@MainActor final class ResourceIconPixelTests: XCTestCase {
    func testSteakKeepsTheClientPixelsAndSharpSixPointTexelsAtBothScales() async throws {
        let materials = try TestResources.java1211Materials(),archive = try ZipArchive(url: MinecraftClient.jar("1.21.1"))
        let data = try XCTUnwrap(archive.read("assets/minecraft/textures/item/cooked_beef.png"))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData,nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
        let native = try XCTUnwrap(InventoryItemIcon.catalog("minecraft:cooked_beef",kind: "item",materials: materials))
        XCTAssertEqual(native.width,16); XCTAssertEqual(native.height,16)
        XCTAssertEqual(native.pixels,Array(try XCTUnwrap(TexturePixel.rgba(image))))
        let ready = try XCTUnwrap(PixelImage.rgba(Data(native.pixels),width: native.width,height: native.height))
        for offset in [CGFloat(0),0.125,0.5] {
            let view = NSHostingView(rootView: CatalogThumbnail(image: ready,name: "Steak",kind: "item",identifier: "minecraft:cooked_beef")
                .frame(width: 96,height: 96).padding(.top,offset).background(Color.white))
            view.frame = CGRect(x: 0,y: 0,width: 96,height: 97); view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            for scale in [1,2] {
                let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: 96*scale,pixelsHigh: 97*scale,
                    bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
                bitmap.size = view.bounds.size; view.cacheDisplay(in: view.bounds,to: bitmap)
                var colors = Set<[UInt8]>()
                let pixels = try XCTUnwrap(bitmap.bitmapData)
                for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
                    let i = y*bitmap.bytesPerRow+x*4
                    if pixels[i+3] != 0 { colors.insert(Array(UnsafeBufferPointer(start: pixels+i,count: 4))) }
                } }
                XCTAssertEqual(colors.count,10,"Extra blended colors at scale \(scale), offset \(offset)")
                var mismatches = 0
                for y in 0..<96*scale { for x in 0..<96*scale {
                    let sourceIndex = ((y/(6*scale))*16+x/(6*scale))*4
                    let destinationIndex = (y+scale)*bitmap.bytesPerRow+x*4
                    for channel in 0..<4 {
                        let expected = native.pixels[sourceIndex+3] == 0 ? 255 : native.pixels[sourceIndex+channel]
                        if pixels[destinationIndex+channel] != expected { mismatches += 1 }
                    }
                } }
                XCTAssertEqual(mismatches,0,"Changed source texels at scale \(scale), offset \(offset)")
                if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                    try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("steak-pixels-\(offset)-\(scale)x.png"))
                }
            }
        }
    }

    func testRecipeReferencesKeepNativeColorsAndTypedBackNavigation() async throws {
        PixelUI.registerFonts()
        let materials = try TestResources.java1211Materials(),library = try XCTUnwrap(WikiLibrary.bundled(clientVersion: "1.21.1")),wiki = WikiSession()
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let openResource: (WikiSchema.Resource) -> Void = { wiki.open($0) }
        defer { host.rootView = AnyView(EmptyView()) }
        await wiki.load(materials: materials)
        wiki.open(.init(resourceID: "minecraft:cooked_beef",kind: .item)); await wiki.load(materials: materials)
        wiki.scrollOffset = 87
        let recipe = try XCTUnwrap(wiki.article?.recipes.first)
        host.rootView = AnyView(WikiRecipeView(recipe: recipe,library: library,materials: materials,openResource: openResource)
            .padding(8).frame(width: 304).foregroundStyle(Appearance.ink).background(Appearance.paper).hoverHints())
        host.frame.size = host.fittingSize
        var ready = false
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if WorkPool.inventory.outstanding == 0,!hints(host).contains(where: { $0.accessibilityHelp()?.contains("Type symbol.") == true }) { ready = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(ready)
        let beef = try XCTUnwrap(InventoryItemIcon.catalog("minecraft:beef",kind: "item",materials: materials))
        let expected = Set(stride(from: 0,to: beef.pixels.count,by: 4).filter { beef.pixels[$0+3] == 255 }.map { Array(beef.pixels[$0..<$0+3]) })
        for scale in [1,2] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(host.bounds.width)*scale,pixelsHigh: Int(host.bounds.height)*scale,
                bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            bitmap.size = host.bounds.size; host.cacheDisplay(in: host.bounds,to: bitmap)
            let bytes = try XCTUnwrap(bitmap.bitmapData)
            var actual = Set<[UInt8]>()
            for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
                let index = y*bitmap.bytesPerRow+x*4
                actual.insert(Array(UnsafeBufferPointer(start: bytes+index,count: 3)))
            } }
            XCTAssertTrue(expected.isSubset(of: actual),"The ingredient lost its native colors at scale \(scale)")
        }
        XCTAssertTrue(hints(host).contains { $0.accessibilityHelp() == "Raw Beef\nOpen local reference." })
        XCTAssertTrue(hints(host).contains { $0.accessibilityHelp() == "Steak ×1\nOpen local reference." })
        openResource(.init(resourceID: try XCTUnwrap(library.ingredients(XCTUnwrap(recipe.slots.first)).first),kind: .item))
        await Task.yield(); await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource,.init(resourceID: "minecraft:beef",kind: .item))
        XCTAssertTrue(wiki.goBack()); await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource,.init(resourceID: "minecraft:cooked_beef",kind: .item)); XCTAssertEqual(wiki.scrollOffset,87)
        wiki.open(.init(resourceID: "minecraft:oak_planks",kind: .block)); await wiki.load(materials: materials); wiki.scrollOffset = 39
        let planks = try XCTUnwrap(wiki.article?.recipes.first)
        host.rootView = AnyView(WikiRecipeView(recipe: planks,library: library,materials: materials,openResource: openResource)
            .padding(8).frame(width: 304).hoverHints())
        host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded(); await Task.yield()
        openResource(.init(resourceID: try XCTUnwrap(planks.result?.resourceID),kind: .item))
        await Task.yield(); await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource,.init(resourceID: "minecraft:oak_planks",kind: .item))
        XCTAssertTrue(wiki.goBack()); await wiki.load(materials: materials)
        XCTAssertEqual(wiki.article?.resource,.init(resourceID: "minecraft:oak_planks",kind: .block)); XCTAssertEqual(wiki.scrollOffset,39)
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints) }
}
