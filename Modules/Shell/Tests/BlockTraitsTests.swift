import Analysis
import Assets
import Formats
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class BlockTraitsTests: XCTestCase {
    func testColoredWoolIsNotALightAndLeavesAreNotTimber() {
        for name in ["minecraft:light_blue_wool", "minecraft:light_gray_wool", "minecraft:light_blue_concrete"] {
            XCTAssertFalse(BlockTraits(.init(name: name, properties: [:])).light)
            XCTAssertNotEqual(SelectionProjections.family(name), "light")
        }
        XCTAssertEqual(MaterialCategories.family("minecraft:oak_leaves"), "nature")
        XCTAssertEqual(MaterialCategories.family("minecraft:oak_planks"), "wood")
        XCTAssertEqual(MaterialCategories.family("minecraft:ladder"), "wood")
        XCTAssertEqual(SelectionProjections.family("minecraft:oak_leaves"), "plant")
        XCTAssertEqual(SelectionProjections.family("minecraft:oak_log"), "log")
        XCTAssertEqual(SelectionProjections.family("minecraft:oak_door"), "wood")
        XCTAssertEqual(SelectionProjections.family("minecraft:sea_lantern"), "light")
    }

    func testTagsClassifyCustomGroundAndProtectedCrops() throws {
        let guide = ResourceGuide(entries: [
            .init(id: "mod:rock", name: "Rock", kinds: ["block"], description: "", tags: ["minecraft:base_stone_overworld"], properties: [:]),
            .init(id: "mod:plant", name: "Plant", kinds: ["block"], description: "", tags: ["minecraft:crops"], properties: [:]),
        ])
        let rock = BlockState(name: "mod:rock", properties: [:])
        let plant = BlockState(name: "mod:plant", properties: [:])
        XCTAssertTrue(TerrainBrush.isGround(rock, guide: guide))
        XCTAssertFalse(TerrainBrush.isGround(.init(name: "minecraft:bedrock", properties: [:]), guide: guide))
        XCTAssertTrue(BlockTraits(plant, guide: guide).foliage)
        let source = BlockClipboard(dataVersion: 3955, size: .init(1, 1, 1), palette: [plant], indices: [0], objects: [])
        let protected = try FoliageCleanup.build(source, guide: guide)
        XCTAssertEqual(protected.removed, 0)
        XCTAssertEqual(protected.protected, 1)
        XCTAssertEqual(try FoliageCleanup.build(source, guide: guide, keepCrops: false).removed, 1)
    }

    func testUnknownNamesDoNotBecomeVanillaTerrainOrPlants() {
        for name in ["mod:stone", "mod:wheat", "mod:oak_leaves", "mod:oak_door"] {
            let traits = BlockTraits(.init(name: name, properties: [:]))
            XCTAssertFalse(traits.ground)
            XCTAssertFalse(traits.foliage)
            XCTAssertFalse(traits.wood)
        }
        XCTAssertTrue(BlockTraits(.init(name: "minecraft:fern", properties: [:])).crossPlant)
        XCTAssertFalse(BlockTraits(.init(name: "minecraft:oak_leaves", properties: [:])).crossPlant)
    }

    func testLightCategoryAndActiveSourceHaveDifferentMeanings() throws {
        let catalog = try BlockCatalog.shared.get()
        for name in [
            "redstone_lamp", "campfire", "soul_campfire", "redstone_torch", "redstone_wall_torch", "candle", "candle_cake", "red_candle", "red_candle_cake",
        ] {
            let unlit = try BlockCatalog.resolve(name + "[lit=false]")
            let lit = try BlockCatalog.resolve(name + "[lit=true]")
            XCTAssertTrue(BlockTraits(unlit).light, name)
            XCTAssertFalse(try BlockTraits.emitsLight(unlit, catalog: catalog), name)
            XCTAssertTrue(try BlockTraits.emitsLight(lit, catalog: catalog), name)
        }
        XCTAssertFalse(try BlockTraits.emitsLight(.init(name: "minecraft:redstone_lamp", properties: [:]), catalog: catalog))
        XCTAssertFalse(try BlockTraits.emitsLight(.init(name: "minecraft:candle", properties: [:]), catalog: catalog))
        XCTAssertTrue(try BlockTraits.emitsLight(.init(name: "minecraft:campfire", properties: [:]), catalog: catalog))
        XCTAssertTrue(try BlockTraits.emitsLight(.init(name: "minecraft:torch", properties: [:]), catalog: catalog))
        XCTAssertFalse(try BlockTraits.emitsLight(BlockCatalog.resolve("light[level=0]"), catalog: catalog))
        XCTAssertTrue(try BlockTraits.emitsLight(BlockCatalog.resolve("light[level=15]"), catalog: catalog))
        for name in ["minecraft:light_gray_wool", "mod:torch", "mod:redstone_lamp"] {
            XCTAssertFalse(try BlockTraits.emitsLight(.init(name: name, properties: ["lit": "true"]), catalog: catalog), name)
        }
    }
}
