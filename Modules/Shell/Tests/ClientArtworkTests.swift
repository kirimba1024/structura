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
            return try CommandArtworkStore.load(client: client, tint: SIMD3(38, 59, 48))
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
        let resources = try XCTUnwrap(PixelUI.bundle.resourceURL)
        for path in ["CommandArt/custom", "CommandArt/menu"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: resources.appendingPathComponent(path).path), path)
        }
        let result = try await WorkPool.inventory.run {
            try CommandArtworkStore.load(client: nil, tint: SIMD3(38, 59, 48))
        }
        XCTAssertEqual(result.issues, [])
        XCTAssertEqual(Set(result.images.regular.keys), ["pawprint", "pawprint.fill", "speaker.slash.fill"])
        for name in ["folder", "structura.save", "cursorarrow", "eraser", "mountain.2"] {
            XCTAssertNil(result.images.regular[name], name)
        }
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

    func testStatusArtworkPreservesPixelsAtIntegerScaleAndKeepsAlpha() {
        let icon = ObjectIcon(width: 2, height: 1, pixels: [255, 0, 0, 255, 0, 255, 0, 255], outlined: false)
        let big = ClientArtwork.resized(icon, side: 4)
        XCTAssertEqual(Array(big.pixels[4 * 4..<6 * 4]), [255, 0, 0, 255, 255, 0, 0, 255])
        let translucent = ObjectIcon(width: 1, height: 1, pixels: [255, 0, 0, 128], outlined: false)
        XCTAssertEqual(ClientArtwork.resized(translucent, side: 1).pixels, translucent.pixels)
        XCTAssertEqual(ClientArtwork.resized(translucent, side: 1, tint: SIMD3(0, 100, 200)).pixels, [0, 100, 200, 128])
    }
}
