import Assets
import Formats
import WorldModel
import XCTest

final class BlockTraitCatalogTests: XCTestCase {
    func testLightQueriesUsePreparedDefaultsAndExplicitValues() throws {
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let lamp = try XCTUnwrap(blocks["minecraft:redstone_lamp"])
        blocks["minecraft:redstone_lamp"] = .init(defaults: ["lit": "true"], properties: lamp.properties)
        let light = try XCTUnwrap(blocks["minecraft:light"])
        var defaults = light.defaults
        defaults["level"] = "15"
        blocks["minecraft:light"] = .init(defaults: defaults, properties: light.properties)
        let catalog = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let state = BlockState(name: "minecraft:redstone_lamp", properties: [:])
        XCTAssertFalse(try BlockTraits.emitsLight(state, catalog: original))
        XCTAssertTrue(try BlockTraits.emitsLight(state, catalog: catalog))
        XCTAssertFalse(try BlockTraits.emitsLight(.init(name: state.name, properties: ["lit": "false"]), catalog: catalog))
        XCTAssertTrue(try BlockTraits.emitsLight(.init(name: "minecraft:light", properties: [:]), catalog: catalog))
        XCTAssertFalse(try BlockTraits.emitsLight(.init(name: "minecraft:light", properties: ["level": "0"]), catalog: catalog))
        XCTAssertTrue(try BlockTraits.emitsLight(.init(name: "minecraft:torch", properties: [:]), catalog: catalog))
        for name in ["minecraft:unknown_candle", "mod:torch", "mod:redstone_lamp", "minecraft:light_blue_wool"] {
            XCTAssertFalse(try BlockTraits.emitsLight(.init(name: name, properties: ["lit": "true"]), catalog: catalog), name)
        }
    }

    func testUnknownConsumedPropertiesDoNotBecomeInactiveSources() throws {
        let catalog = try BlockCatalog.shared.get()
        for state in [
            BlockState(name: "minecraft:redstone_lamp", properties: ["lit": "unknown"]),
            BlockState(name: "minecraft:torch", properties: ["lit": "false"]),
            BlockState(name: "minecraft:light", properties: ["level": "16"]),
        ] {
            XCTAssertThrowsError(try BlockTraits.emitsLight(state, catalog: catalog)) { error in
                XCTAssertTrue(error.localizedDescription.contains("active light state is unknown"))
            }
        }
        let incomplete = BlockCatalog(
            version: "test", dataVersion: 3955,
            blocks: ["minecraft:redstone_lamp": .init(defaults: [:], properties: ["lit": ["false", "true"]])])
        XCTAssertThrowsError(try BlockTraits.emitsLight(.init(name: "minecraft:redstone_lamp", properties: [:]), catalog: incomplete))
        XCTAssertFalse(try BlockTraits.emitsLight(.init(name: "minecraft:redstone_lamp", properties: ["lit": "false"]), catalog: incomplete))
        let undefined = BlockCatalog(
            version: "test", dataVersion: 3955, blocks: ["minecraft:redstone_lamp": .init(defaults: ["lit": "false"], properties: [:])])
        XCTAssertThrowsError(try BlockTraits.emitsLight(.init(name: "minecraft:redstone_lamp", properties: [:]), catalog: undefined))
    }

    func testTerrainQueriesUseThePreparedSnowDefaultAndKeepUnknownTerrainUnknown() throws {
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let snow = try XCTUnwrap(blocks["minecraft:snow"])
        blocks["minecraft:snow"] = .init(defaults: ["layers": "8"], properties: snow.properties)
        let changed = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let state = BlockState(name: "minecraft:snow", properties: [:])
        XCTAssertEqual(BlockTraits.terrainSurface(state, catalog: original), false)
        XCTAssertEqual(BlockTraits.terrainSurface(state, catalog: changed), true)
        XCTAssertEqual(BlockTraits.terrainSurface(.init(name: state.name, properties: ["layers": "1"]), catalog: changed), false)
        XCTAssertNil(BlockTraits.terrainSurface(.init(name: state.name, properties: ["layers": "9"]), catalog: changed))
        XCTAssertNil(BlockTraits.terrainSurface(.init(name: "mod:stone", properties: [:]), catalog: changed))
        XCTAssertNil(BlockTraits.terrainSurface(.omitted, catalog: changed))
        XCTAssertEqual(BlockTraits.terrainSurface(.init(name: "minecraft:oak_planks", properties: [:]), catalog: changed), false)
    }
}
