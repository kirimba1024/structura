import Assets
import TestSupport
import WorldModel
import XCTest

final class ItemTextureModelsTests: XCTestCase {
    private var atlas: ObjectAtlas {
        ObjectAtlas(width: 3,height: 1,pixels: Array(repeating: 255,count: 12),tiles: [
            "item/first":.init(origin: .zero,size: SIMD2(repeating: 1)),
            "item/second":.init(origin: SIMD2(1,0),size: SIMD2(repeating: 1)),
            "item/third":.init(origin: SIMD2(2,0),size: SIMD2(repeating: 1))])
    }

    func testInheritedLayersAndTextureAliasesUseTheClientModel() throws {
        let files = [
            ("assets/minecraft/models/item/base.json",##"{"textures":{"layer0":"#base","base":"minecraft:item/first","layer1":"item/second"}}"##),
            ("assets/minecraft/models/item/clock.json",#"{"parent":"item/base","textures":{"base":"item/third"}}"#)]
        let result = try ItemTextureModels.load(TestResources.archive(files.map { ($0.0,Data($0.1.utf8)) }),atlas: atlas)
        XCTAssertEqual(result.textures["minecraft:clock"],["item/third","item/second"])
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testModernDefaultBranchesOverrideLegacyNamesWithoutInventingState() throws {
        let files = [
            ("assets/minecraft/models/item/clock.json",#"{"textures":{"layer0":"item/first"}}"#),
            ("assets/minecraft/models/item/clock_00.json",#"{"textures":{"layer0":"item/second"}}"#),
            ("assets/minecraft/items/clock.json",#"{"model":{"type":"minecraft:condition","on_false":{"type":"minecraft:select","fallback":{"type":"minecraft:range_dispatch","entries":[{"threshold":0,"model":{"type":"minecraft:model","model":"minecraft:item/clock_00"}}]}}}}"#)]
        let result = try ItemTextureModels.load(TestResources.archive(files.map { ($0.0,Data($0.1.utf8)) }),atlas: atlas)
        XCTAssertEqual(result.textures["minecraft:clock"],["item/second"])
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testBrokenItemModelsAreReportedAndDoNotHideHealthyItems() throws {
        let files = [
            ("assets/minecraft/models/item/good.json",#"{"textures":{"layer0":"item/first"}}"#),
            ("assets/minecraft/models/item/cyclic.json",#"{"parent":"item/cyclic"}"#),
            ("assets/minecraft/models/item/missing.json",#"{"textures":{"layer0":"item/absent"}}"#)]
        let result = try ItemTextureModels.load(TestResources.archive(files.map { ($0.0,Data($0.1.utf8)) }),atlas: atlas)
        XCTAssertEqual(result.textures["minecraft:good"],["item/first"])
        XCTAssertNil(result.textures["minecraft:cyclic"])
        XCTAssertNil(result.textures["minecraft:missing"])
        XCTAssertEqual(result.issues.count,2)
        XCTAssertTrue(result.issues.contains { $0.contains("minecraft:cyclic") })
        XCTAssertTrue(result.issues.contains { $0.contains("minecraft:missing") })
    }

    func testMissingModelOutlineHasItsOwnOpaqueTexelWithoutClientTextures() throws {
        let atlas = try ObjectAtlas.load(TestResources.archive([]))
        try atlas.validate()
        let tile = try XCTUnwrap(atlas.tiles[ObjectAtlas.placeholderTexture])
        let offset = (Int(tile.origin.x)+Int(tile.origin.y)*atlas.width)*4
        XCTAssertEqual(Array(atlas.pixels[offset..<offset+4]),[255,255,255,255])
    }
}
