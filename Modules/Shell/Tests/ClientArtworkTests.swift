import Analysis
import AppKit
import Assets
import Concurrency
import Formats
import PixelUI
import SwiftUI
import TestSupport
import XCTest

@testable import Shell

@MainActor enum NativeCommandTestImages {
    private static var cached: CommandArtworkStore.Result?
    static func load() async throws -> CommandArtworkStore.Result {
        if let cached { return cached }
        let result = try await WorkPool.inventory.run {
            let client = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
            return try CommandArtworkStore.load(client: client, materials: TestResources.java1211Materials(), tint: SIMD3(38, 59, 48))
        }
        cached = result
        return result
    }
}

final class ClientArtworkTests: XCTestCase {
    @MainActor func testFileAndEditorArtworkDoesNotRequireAMinecraftClient() async throws {
        let owners = [Bundle.main.bundleURL, Bundle(for: Self.self).bundleURL].map { $0.standardizedFileURL.path + "/" }
        XCTAssertTrue(
            owners.contains { PixelUI.bundle.bundleURL.standardizedFileURL.path.hasPrefix($0) },
            "Command artwork must be embedded in the application or test bundle")
        let result = try await WorkPool.inventory.run {
            try CommandArtworkStore.load(client: nil, materials: nil, tint: SIMD3(38, 59, 48))
        }
        XCTAssertEqual(result.issues, [])
        for name in [
            "folder", "structura.save", "trash", "doc.on.doc", "doc.on.clipboard", "move.3d", "cursorarrow", "eraser", "camera", "eyedropper",
            "slider.horizontal.3", "checkmark", "xmark",
        ] {
            XCTAssertNotNil(result.images.regular[name], name)
        }
        XCTAssertNil(result.images.regular["puzzlepiece.extension"])
    }

    func testOnlyRequestedClientImagesAreReadAndInvalidPNGDoesNotHideValidArt() throws {
        let pixels: [UInt8] = [230, 40, 60, 255]
        let png = try ExportImages.png(pixels, width: 1, height: 1)
        let archive = try TestResources.archive([
            ("assets/minecraft/textures/item/brush.png", png),
            ("assets/minecraft/textures/item/broken.png", Data([1, 2, 3])),
            ("assets/minecraft/textures/item/unrequested.png", Data([4, 5, 6])),
            ("setup.command", Data("not executed".utf8)),
        ])
        let result = try ClientArtwork.load(archive, textures: ["item/brush", "item/broken"], glyphs: [])
        XCTAssertEqual(result.textures["item/brush"]?.pixels, pixels)
        XCTAssertNil(result.textures["item/unrequested"])
        XCTAssertEqual(result.issues.count, 1)
        XCTAssertTrue(result.issues[0].contains("broken.png"))
        let invalid = try ClientArtwork.load(archive, textures: ["../brush"], glyphs: [])
        XCTAssertTrue(invalid.textures.isEmpty)
        XCTAssertEqual(invalid.issues.count, 1)
        XCTAssertThrowsError(try ClientArtwork.load(archive, textures: Set((0..<193).map { "item/\($0)" }), glyphs: []))
        XCTAssertThrowsError(try ClientArtwork.load(archive, textures: ["item/brush"], glyphs: [], check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testBitmapGlyphsFollowTheClientReferenceAndAlphaIsKept() throws {
        let png = try ExportImages.png([255, 255, 255, 0, 255, 255, 255, 255], width: 2, height: 1)
        let archive = try TestResources.archive([
            ("assets/minecraft/font/default.json", Data(#"{"providers":[{"type":"reference","id":"minecraft:include/custom"}]}"#.utf8)),
            ("assets/minecraft/font/include/custom.json", Data(#"{"providers":[{"type":"bitmap","file":"minecraft:font/custom.png","chars":["?"]}]}"#.utf8)),
            ("assets/minecraft/textures/font/custom.png", png),
        ])
        let result = try ClientArtwork.load(archive, textures: [], glyphs: ["?", "??", "X"])
        XCTAssertEqual(result.glyphs["?"]?.pixels, [255, 255, 255, 255])
        XCTAssertEqual(result.glyphs["??"]?.width, 3)
        XCTAssertEqual(result.glyphs["??"]?.pixels, [255, 255, 255, 255, 0, 0, 0, 0, 255, 255, 255, 255])
        XCTAssertEqual(result.issues, ["Missing Minecraft interface glyph: X"])
    }

    func testCompositionPreservesReadyPixelsAtIntegerScaleAndQuarterTurns() {
        let icon = ObjectIcon(width: 2, height: 1, pixels: [255, 0, 0, 255, 0, 255, 0, 255], outlined: false)
        let turned = ClientArtwork.compose([.init(icon, side: 2, turn: 1)], side: 2)
        XCTAssertEqual(turned.pixels, [0, 0, 0, 0, 255, 0, 0, 255, 0, 0, 0, 0, 0, 255, 0, 255])
        let big = ClientArtwork.compose([.init(icon, side: 4)], side: 4)
        XCTAssertEqual(Array(big.pixels[4 * 4..<6 * 4]), [255, 0, 0, 255, 255, 0, 0, 255])
        let over = ClientArtwork.compose(
            [
                .init(ObjectIcon(width: 1, height: 1, pixels: [0, 0, 255, 255], outlined: false), side: 1),
                .init(ObjectIcon(width: 1, height: 1, pixels: [255, 0, 0, 128], outlined: false), side: 1),
            ], side: 1)
        XCTAssertEqual(over.pixels, [128, 0, 127, 255])
    }
}
