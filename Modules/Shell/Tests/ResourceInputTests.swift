import Analysis
import Assets
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import XCTest

@testable import Shell

final class ResourceInputTests: XCTestCase {
    private func atlas() -> ObjectAtlas {
        ObjectAtlas(
            width: 16, height: 16, pixels: Array(repeating: 255, count: 1024),
            tiles: ["font/ascii": AtlasTile(origin: .zero, size: SIMD2(16, 16))])
    }

    private func font(_ provider: String, files: [(String, Data)] = []) throws -> ZipArchive {
        try TestResources.archive([("assets/minecraft/font/default.json", Data(("{\"providers\":[" + provider + "]}").utf8))] + files)
    }

    func testEmptyFontReferencesReturnAnError() throws {
        for id in ["", ":", ":default", "minecraft:"] {
            var atlas = atlas()
            let archive = try font("{\"type\":\"reference\",\"id\":\"" + id + "\"}")
            XCTAssertThrowsError(try BitmapFont.load(archive, atlas: &atlas))
        }
    }

    func testOverflowingBitmapMetricsReturnAnError() throws {
        for metrics in ["\"height\":1e308", "\"ascent\":1e308"] {
            var atlas = atlas()
            let archive = try font("{\"type\":\"bitmap\",\"file\":\"font/ascii.png\",\"chars\":[\"A\"]," + metrics + "}")
            XCTAssertThrowsError(try BitmapFont.load(archive, atlas: &atlas))
        }
        var atlas = atlas()
        let valid = try font(#"{"type":"bitmap","file":"font/ascii.png","chars":["A"],"height":8,"ascent":7}"#)
        XCTAssertEqual(try BitmapFont.load(valid, atlas: &atlas)[65]?.advance, 9)
    }

    func testBitmapFontRejectsInvalidAtlasBeforeReadingPixels() throws {
        let archive = try font(#"{"type":"bitmap","file":"font/ascii.png","chars":["A"]}"#)
        let invalid = [
            ObjectAtlas(width: Int.max, height: 16, pixels: [], tiles: [:]),
            ObjectAtlas(width: 16, height: 16, pixels: [], tiles: atlas().tiles),
        ]
        for var value in invalid { XCTAssertThrowsError(try BitmapFont.load(archive, atlas: &value)) }
        for origin in [SIMD2<Float>(-1, 0), SIMD2(1, 0), SIMD2(.nan, 0), SIMD2(.infinity, 0), SIMD2(0.5, 0)] {
            var value = ObjectAtlas(
                width: 16, height: 16, pixels: atlas().pixels,
                tiles: ["font/ascii": AtlasTile(origin: origin, size: SIMD2(16, 16))])
            XCTAssertThrowsError(try BitmapFont.load(archive, atlas: &value))
        }
    }

    func testFontProviderFailurePreservesAtlasAndAllowsRetry() throws {
        let hex = try TestResources.archive([("glyph.hex", Data(("0041:" + String(repeating: "F", count: 32)).utf8))]).data
        let provider = #"{"type":"unihex","hex_file":"font/glyph.zip"}"#
        let files = [("assets/minecraft/font/glyph.zip", hex)]
        let invalid = try font(provider + #",{"type":"bitmap","file":"font/ascii.png","chars":["B"],"height":1e308}"#, files: files)
        var value = atlas()
        let before = value
        XCTAssertThrowsError(try BitmapFont.load(invalid, atlas: &value))
        XCTAssertEqual(value.width, before.width)
        XCTAssertEqual(value.height, before.height)
        XCTAssertEqual(value.pixels, before.pixels)
        XCTAssertEqual(Set(value.tiles.keys), Set(before.tiles.keys))
        let valid = try font(provider, files: files)
        XCTAssertEqual(try BitmapFont.load(valid, atlas: &value)[65]?.texture, "font/generated/65")
        XCTAssertNotNil(value.tiles["font/generated/65"])
        try value.validate()
    }

    func testOverflowingRasterGlyphMetricsPreserveAtlas() throws {
        var value = atlas()
        let glyph = RasterGlyph(code: 65, width: 2, height: 1, alpha: [255, 255], ascent: 1, advance: 2, scale: .greatestFiniteMagnitude)
        XCTAssertThrowsError(try FontRaster.append([glyph], to: &value))
        XCTAssertEqual(value.pixels, atlas().pixels)
        XCTAssertNil(value.tiles["font/generated/65"])
    }

    func testLegacyUnicodeRejectsAnUndersizedPage() throws {
        var widths = Data(repeating: 0, count: 65536)
        widths[65535] = 15
        let archive = try font(
            #"{"type":"legacy_unicode","sizes":"font/sizes.bin","template":"font/page_%s.png"}"#,
            files: [("assets/minecraft/font/sizes.bin", widths)])
        var atlas = ObjectAtlas(
            width: 16, height: 16, pixels: Array(repeating: 255, count: 1024),
            tiles: ["font/page_ff": AtlasTile(origin: .zero, size: SIMD2(16, 16))])
        XCTAssertThrowsError(try BitmapFont.load(archive, atlas: &atlas))
    }

    func testInvalidRasterGlyphsDoNotPartiallyModifyTheAtlas() throws {
        let good = RasterGlyph(code: 65, width: 1, height: 1, alpha: [255], ascent: 1, advance: 2, scale: 1)
        let invalid = [
            RasterGlyph(code: 66, width: 16, height: 1, alpha: Array(repeating: 255, count: 16), ascent: 1, advance: 2, scale: 1),
            RasterGlyph(code: 66, width: 1, height: 1, alpha: [], ascent: 1, advance: 2, scale: 1),
            RasterGlyph(code: 66, width: 1, height: 1, alpha: [255], ascent: .infinity, advance: 2, scale: 1),
        ]
        for glyph in invalid {
            var atlas = atlas()
            let before = atlas.pixels
            XCTAssertThrowsError(try FontRaster.append([good, glyph], to: &atlas))
            XCTAssertEqual(atlas.pixels, before)
            XCTAssertNil(atlas.tiles["font/generated/65"])
        }
        var empty = ObjectAtlas(width: 16, height: 0, pixels: [], tiles: [:])
        XCTAssertThrowsError(try FontRaster.append([good], to: &empty))
        var valid = ObjectAtlas(width: 16, height: 16, pixels: Array(repeating: 0, count: 1024), tiles: [:])
        XCTAssertEqual(try FontRaster.append([good], to: &valid)[65]?.advance, 2)
    }

    func testPaletteTextureNameCollisionIsRejectedBeforeAtlasWrites() throws {
        func png(_ width: Int, _ height: Int) throws -> Data {
            try ExportImages.png(Array(repeating: 255, count: width * height * 4), width: width, height: height)
        }
        let archive = try TestResources.archive([
            ("assets/minecraft/textures/entity/base.png", try png(1, 1)),
            ("assets/minecraft/textures/entity/base_gold.png", try png(1900, 32)),
            ("assets/minecraft/textures/test/key.png", try png(1, 1)),
            ("assets/minecraft/textures/test/gold.png", try png(1, 1)),
            (
                "assets/minecraft/atlases/armor_trims.json",
                Data(
                    #"{"sources":[{"type":"paletted_permutations","textures":["minecraft:entity/base"],"palette_key":"minecraft:test/key","permutations":{"gold":"minecraft:test/gold"}}]}"#
                        .utf8)
            ),
        ])
        XCTAssertThrowsError(try ObjectAtlas.load(archive)) { XCTAssertTrue($0.localizedDescription.contains("Duplicate")) }
    }
}
