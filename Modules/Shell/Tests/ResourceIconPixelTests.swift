import AppKit
import Assets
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
}
