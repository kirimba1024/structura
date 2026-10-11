import Analysis
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import Assets
@testable import WorldModel
import XCTest
@testable import Shell

final class BlockTraitsTests: XCTestCase {
    func testColoredWoolIsNotALightAndLeavesAreNotTimber() {
        for name in ["minecraft:light_blue_wool","minecraft:light_gray_wool","minecraft:light_blue_concrete"] {
            XCTAssertFalse(BlockTraits(.init(name: name,properties: [:])).light)
            XCTAssertNotEqual(SelectionProjections.family(name),"light")
        }
        XCTAssertEqual(MaterialCategories.family("minecraft:oak_leaves"),"nature")
        XCTAssertEqual(MaterialCategories.family("minecraft:oak_planks"),"wood")
        XCTAssertEqual(MaterialCategories.family("minecraft:ladder"),"wood")
        XCTAssertEqual(SelectionProjections.family("minecraft:oak_leaves"),"plant")
        XCTAssertEqual(SelectionProjections.family("minecraft:oak_log"),"log")
        XCTAssertEqual(SelectionProjections.family("minecraft:oak_door"),"wood")
        XCTAssertEqual(SelectionProjections.family("minecraft:sea_lantern"),"light")
    }

    func testTagsClassifyCustomGroundAndProtectedCrops() throws {
        let guide = ResourceGuide(entries: [
            .init(id: "mod:rock",name: "Rock",kinds: ["block"],description: "",tags: ["minecraft:base_stone_overworld"],properties: [:]),
            .init(id: "mod:plant",name: "Plant",kinds: ["block"],description: "",tags: ["minecraft:crops"],properties: [:])
        ])
        let rock = BlockState(name: "mod:rock",properties: [:]),plant = BlockState(name: "mod:plant",properties: [:])
        XCTAssertTrue(TerrainBrush.isGround(rock,guide: guide))
        XCTAssertFalse(TerrainBrush.isGround(.init(name: "minecraft:bedrock",properties: [:]),guide: guide))
        XCTAssertTrue(BlockFilter(family: .foliage).matches(plant,guide: guide))
        let source = BlockClipboard(dataVersion: 3955,size: .init(1,1,1),palette: [plant],indices: [0],objects: [])
        let protected = try FoliageCleanup.build(source,guide: guide)
        XCTAssertEqual(protected.removed,0)
        XCTAssertEqual(protected.protected,1)
        XCTAssertEqual(try FoliageCleanup.build(source,guide: guide,keepCrops: false).removed,1)
    }

    func testUnknownNamesDoNotBecomeVanillaTerrainOrPlants() {
        for name in ["mod:stone","mod:wheat","mod:oak_leaves","mod:oak_door"] {
            let traits = BlockTraits(.init(name: name,properties: [:]))
            XCTAssertFalse(traits.ground)
            XCTAssertFalse(traits.foliage)
            XCTAssertFalse(traits.wood)
        }
        XCTAssertTrue(BlockTraits(.init(name: "minecraft:fern",properties: [:])).crossPlant)
        XCTAssertFalse(BlockTraits(.init(name: "minecraft:oak_leaves",properties: [:])).crossPlant)
    }

    func testLightCategoryAndActiveSourceHaveDifferentMeanings() throws {
        for name in ["redstone_lamp","campfire","soul_campfire","redstone_torch","redstone_wall_torch","candle","candle_cake","red_candle","red_candle_cake"] {
            let unlit = BlockTraits(try BlockCatalog.resolve(name+"[lit=false]"))
            let lit = BlockTraits(try BlockCatalog.resolve(name+"[lit=true]"))
            XCTAssertTrue(unlit.light,name)
            XCTAssertFalse(unlit.emitsLight,name)
            XCTAssertTrue(lit.emitsLight,name)
        }
        XCTAssertFalse(BlockTraits(.init(name: "minecraft:redstone_lamp",properties: [:])).emitsLight)
        XCTAssertFalse(BlockTraits(.init(name: "minecraft:candle",properties: [:])).emitsLight)
        XCTAssertTrue(BlockTraits(.init(name: "minecraft:campfire",properties: [:])).emitsLight)
        XCTAssertTrue(BlockTraits(.init(name: "minecraft:torch",properties: [:])).emitsLight)
        XCTAssertFalse(BlockTraits(try BlockCatalog.resolve("light[level=0]")).emitsLight)
        XCTAssertTrue(BlockTraits(try BlockCatalog.resolve("light[level=15]")).emitsLight)
        for name in ["minecraft:light_gray_wool","mod:torch","mod:redstone_lamp"] {
            XCTAssertFalse(BlockTraits(.init(name: name,properties: ["lit":"true"])).emitsLight,name)
        }
    }
}
