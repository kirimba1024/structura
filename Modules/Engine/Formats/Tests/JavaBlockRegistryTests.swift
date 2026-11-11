import WorldModel
import XCTest

@testable import Formats

final class JavaBlockRegistryTests: XCTestCase {
    func testVerifiedPropertiesRejectNewInvalidValuesButKeepExistingForeignProperties() throws {
        let schema = try JavaBlockRegistry.schema(dataVersion: 3955)
        let previous = BlockState(name: "minecraft:oak_log", properties: ["axis": "y", "example:variant": "keep"])
        let changed = BlockState(name: "minecraft:oak_log", properties: ["axis": "x", "example:variant": "keep"])
        XCTAssertNil(schema.restriction(changed, preserving: previous))
        XCTAssertNotNil(schema.restriction(changed))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:oak_log", properties: ["axis": "diagonal"]), preserving: previous))
        XCTAssertNotNil(schema.restriction(.init(name: "oak_log", properties: ["axis": "diagonal"])))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:stone", properties: ["axis": "x"])))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:oak_log", properties: ["axis": "x", "example:variant": "changed"]), preserving: previous))
        XCTAssertNil(schema.restriction(.init(name: "example:machine", properties: ["axis": "diagonal"])))
        XCTAssertNil(schema.restriction(.init(name: "minecraft:oak_log", properties: [:])))
    }

    func testIncompleteHistoricalPropertiesAreNotUsedAsACompleteWriteSchema() throws {
        let schema = try JavaBlockRegistry.schema(dataVersion: 3465)
        let stairs = try BlockCatalog.resolve("minecraft:oak_stairs[waterlogged=true]")
        XCTAssertNil(schema.definitions)
        XCTAssertNil(schema.restriction(stairs))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:crafter", properties: [:])))
        XCTAssertNotNil(schema.restriction(.init(name: "crafter", properties: [:])))
    }

    func testInstalledOlderVersionsRejectInvalidPropertiesAndKeepWaterlogging() throws {
        for version in [3700, 3837] {
            let schema = try JavaBlockRegistry.schema(dataVersion: version)
            XCTAssertNotNil(schema.definitions)
            XCTAssertNil(schema.restriction(.init(name: "minecraft:oak_stairs", properties: ["facing": "north", "waterlogged": "true"])))
            XCTAssertNotNil(schema.restriction(.init(name: "minecraft:oak_stairs", properties: ["facing": "up"])))
            XCTAssertNotNil(schema.restriction(.init(name: "minecraft:stone", properties: ["waterlogged": "true"])))
        }
        let old = try JavaBlockRegistry.schema(dataVersion: 3700)
        let new = try JavaBlockRegistry.schema(dataVersion: 3837)
        let ominous = BlockState(name: "minecraft:trial_spawner", properties: ["ominous": "true"])
        XCTAssertNotNil(old.restriction(ominous))
        XCTAssertNil(new.restriction(ominous))
    }

    func testVerifiedWaterloggedStatesUpgradeWithoutChangingWaterOrNeighborBlocks() throws {
        for version in [3700, 3837] {
            let stairs = BlockState(name: "minecraft:oak_stairs", properties: ["facing": "east", "half": "bottom", "shape": "straight", "waterlogged": "true"])
            let leaves = BlockState(name: "minecraft:oak_leaves", properties: ["distance": "7", "persistent": "false", "waterlogged": "true"])
            let input = BlockClipboard(dataVersion: version, size: SIMD3(3, 1, 1), palette: [stairs, leaves, .air], indices: [0, 1, 2], objects: [])
            let result = try JavaTranslation.upgrade(input)
            XCTAssertTrue(result.warnings.isEmpty)
            XCTAssertEqual(result.value.dataVersion, 3955)
            XCTAssertEqual(result.value.state(.zero), stairs)
            XCTAssertEqual(result.value.state(.init(x: 1, y: 0, z: 0)), leaves)
            XCTAssertEqual(result.value.state(.init(x: 2, y: 0, z: 0)), .air)
        }
    }

    func testKnownOlderRegistriesRejectNewBlockNamesAndKeepCommonNames() throws {
        for version in [2860, 3465] {
            let names = try JavaBlockRegistry.names(dataVersion: version)
            XCTAssertTrue(names.contains("minecraft:stone"))
            XCTAssertTrue(names.contains("minecraft:air"))
            for name in ["minecraft:crafter", "minecraft:trial_spawner", "minecraft:heavy_core"] { XCTAssertFalse(names.contains(name)) }
        }
        let previous = try JavaBlockRegistry.names(dataVersion: 3700)
        XCTAssertFalse(previous.contains("minecraft:heavy_core"))
        let current = try JavaBlockRegistry.names(dataVersion: 3955)
        for name in ["minecraft:crafter", "minecraft:trial_spawner", "minecraft:heavy_core"] { XCTAssertTrue(current.contains(name)) }
        XCTAssertEqual(current, Set(try BlockCatalog.shared.get().blocks.keys))
    }

    func testUnlistedSnapshotsUseTheEarlierKnownRegistryAndUnknownErasFail() throws {
        XCTAssertEqual(try JavaBlockRegistry.names(dataVersion: 3466), try JavaBlockRegistry.names(dataVersion: 3465))
        XCTAssertThrowsError(try JavaBlockRegistry.names(dataVersion: 0))
        XCTAssertThrowsError(try JavaBlockRegistry.names(dataVersion: 5000))
    }
}
