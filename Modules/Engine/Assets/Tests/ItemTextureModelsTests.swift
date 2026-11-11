import Assets
import CoreGraphics
import ImageIO
import TestSupport
import WorldModel
import XCTest

final class ItemTextureModelsTests: XCTestCase {
    private var atlas: ObjectAtlas {
        ObjectAtlas(
            width: 3, height: 1, pixels: Array(repeating: 255, count: 12),
            tiles: [
                "item/first": .init(origin: .zero, size: SIMD2(repeating: 1)),
                "item/second": .init(origin: SIMD2(1, 0), size: SIMD2(repeating: 1)),
                "item/third": .init(origin: SIMD2(2, 0), size: SIMD2(repeating: 1)),
            ])
    }

    func testInheritedLayersAndTextureAliasesUseTheClientModel() throws {
        let files = [
            ("assets/minecraft/models/item/base.json", ##"{"textures":{"layer0":"#base","base":"minecraft:item/first","layer1":"item/second"}}"##),
            ("assets/minecraft/models/item/clock.json", #"{"parent":"item/base","textures":{"base":"item/third"}}"#),
        ]
        let result = try ItemTextureModels.load(TestResources.archive(files.map { ($0.0, Data($0.1.utf8)) }), atlas: atlas)
        XCTAssertEqual(result.textures["minecraft:clock"], ["item/third", "item/second"])
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testModernDefaultBranchesOverrideLegacyNamesWithoutInventingState() throws {
        let files = [
            ("assets/minecraft/models/item/clock.json", #"{"textures":{"layer0":"item/first"}}"#),
            ("assets/minecraft/models/item/clock_00.json", #"{"textures":{"layer0":"item/second"}}"#),
            (
                "assets/minecraft/items/clock.json",
                #"{"model":{"type":"minecraft:condition","on_false":{"type":"minecraft:select","fallback":{"type":"minecraft:range_dispatch","entries":[{"threshold":0,"model":{"type":"minecraft:model","model":"minecraft:item/clock_00"}}]}}}}"#
            ),
        ]
        let result = try ItemTextureModels.load(TestResources.archive(files.map { ($0.0, Data($0.1.utf8)) }), atlas: atlas)
        XCTAssertEqual(result.textures["minecraft:clock"], ["item/second"])
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testBrokenItemModelsAreReportedAndDoNotHideHealthyItems() throws {
        let files = [
            ("assets/minecraft/models/item/good.json", #"{"textures":{"layer0":"item/first"}}"#),
            ("assets/minecraft/models/item/cyclic.json", #"{"parent":"item/cyclic"}"#),
            ("assets/minecraft/models/item/missing.json", #"{"textures":{"layer0":"item/absent"}}"#),
        ]
        let result = try ItemTextureModels.load(TestResources.archive(files.map { ($0.0, Data($0.1.utf8)) }), atlas: atlas)
        XCTAssertEqual(result.textures["minecraft:good"], ["item/first"])
        XCTAssertNil(result.textures["minecraft:cyclic"])
        XCTAssertNil(result.textures["minecraft:missing"])
        XCTAssertEqual(result.issues.count, 2)
        XCTAssertTrue(result.issues.contains { $0.contains("minecraft:cyclic") })
        XCTAssertTrue(result.issues.contains { $0.contains("minecraft:missing") })
    }

    func testMissingModelOutlineHasItsOwnOpaqueTexelWithoutClientTextures() throws {
        let atlas = try ObjectAtlas.load(TestResources.archive([]))
        try atlas.validate()
        let tile = try XCTUnwrap(atlas.tiles[ObjectAtlas.placeholderTexture])
        let offset = (Int(tile.origin.x) + Int(tile.origin.y) * atlas.width) * 4
        XCTAssertEqual(Array(atlas.pixels[offset..<offset + 4]), [255, 255, 255, 255])
    }

    func testPalettedItemLayersUseTheArmorBlockAndItemAtlasDefinitions() throws {
        let base = try png([80, 70, 60, 255])
        let gold = try png([10, 20, 30, 255])
        for (name, directory) in [("armor_trims", "textures"), ("blocks", "textures"), ("items", "textures"), ("items", "textures/palettes")] {
            let files: [(String, Data)] = [
                (
                    "assets/minecraft/atlases/\(name).json",
                    Data(
                        #"{"sources":[{"type":"minecraft:paletted_permutations","textures":["minecraft:trims/items/chestplate_trim"],"palette_key":"minecraft:trims/color_palettes/trim_palette","permutations":{"gold":"minecraft:trims/color_palettes/gold"}}]}"#
                            .utf8)
                ),
                ("assets/minecraft/textures/trims/items/chestplate_trim.png", base),
                ("assets/minecraft/\(directory)/trims/color_palettes/trim_palette.png", base),
                ("assets/minecraft/\(directory)/trims/color_palettes/gold.png", gold),
                ("assets/minecraft/textures/item/first.png", base),
                (
                    "assets/minecraft/models/item/chestplate.json",
                    Data(#"{"textures":{"layer0":"minecraft:item/first","layer1":"minecraft:trims/items/chestplate_trim_gold"}}"#.utf8)
                ),
            ]
            let archive = try TestResources.archive(files)
            let atlas = try ObjectAtlas.load(archive)
            let result = try ItemTextureModels.load(archive, atlas: atlas)
            XCTAssertEqual(result.textures["minecraft:chestplate"], ["item/first", "trims/items/chestplate_trim_gold"], name)
            XCTAssertTrue(result.issues.isEmpty, result.issues.joined(separator: "\n"))
            let tile = try XCTUnwrap(atlas.tiles["trims/items/chestplate_trim_gold"], name)
            let offset = (Int(tile.origin.x) + Int(tile.origin.y) * atlas.width) * 4
            XCTAssertEqual(Array(atlas.pixels[offset..<offset + 4]), [10, 20, 30, 255], name)
        }
    }

    private func png(_ pixels: [UInt8]) throws -> Data {
        let data = NSMutableData()
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(
            CGImage(
                width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
