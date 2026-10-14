import XCTest
import WorldModel
@testable import Formats

final class JavaBlockRegistryTests: XCTestCase {
    func testVerifiedPropertiesRejectNewInvalidValuesButKeepExistingForeignProperties() throws {
        let schema = try JavaBlockRegistry.schema(dataVersion: 3955)
        let previous = BlockState(name: "minecraft:oak_log",properties: ["axis":"y","example:variant":"keep"])
        let changed = BlockState(name: "minecraft:oak_log",properties: ["axis":"x","example:variant":"keep"])
        XCTAssertNil(schema.restriction(changed,preserving: previous))
        XCTAssertNotNil(schema.restriction(changed))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:oak_log",properties: ["axis":"diagonal"]),preserving: previous))
        XCTAssertNotNil(schema.restriction(.init(name: "oak_log",properties: ["axis":"diagonal"])))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:stone",properties: ["axis":"x"])))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:oak_log",properties: ["axis":"x","example:variant":"changed"]),preserving: previous))
        XCTAssertNil(schema.restriction(.init(name: "example:machine",properties: ["axis":"diagonal"])))
        XCTAssertNil(schema.restriction(.init(name: "minecraft:oak_log",properties: [:])))
    }

    func testIncompleteHistoricalPropertiesAreNotUsedAsACompleteWriteSchema() throws {
        let schema = try JavaBlockRegistry.schema(dataVersion: 3465)
        let stairs = try BlockCatalog.resolve("minecraft:oak_stairs[waterlogged=true]")
        XCTAssertNil(schema.definitions)
        XCTAssertNil(schema.restriction(stairs))
        XCTAssertNotNil(schema.restriction(.init(name: "minecraft:crafter",properties: [:])))
        XCTAssertNotNil(schema.restriction(.init(name: "crafter",properties: [:])))
    }

    func testKnownOlderRegistriesRejectNewBlockNamesAndKeepCommonNames() throws {
        for version in [2860,3465] {
            let names = try JavaBlockRegistry.names(dataVersion: version)
            XCTAssertTrue(names.contains("minecraft:stone")); XCTAssertTrue(names.contains("minecraft:air"))
            for name in ["minecraft:crafter","minecraft:trial_spawner","minecraft:heavy_core"] { XCTAssertFalse(names.contains(name)) }
        }
        let previous = try JavaBlockRegistry.names(dataVersion: 3700)
        XCTAssertFalse(previous.contains("minecraft:heavy_core"))
        let current = try JavaBlockRegistry.names(dataVersion: 3955)
        for name in ["minecraft:crafter","minecraft:trial_spawner","minecraft:heavy_core"] { XCTAssertTrue(current.contains(name)) }
        XCTAssertEqual(current,Set(try BlockCatalog.shared.get().blocks.keys))
    }

    func testUnlistedSnapshotsUseTheEarlierKnownRegistryAndUnknownErasFail() throws {
        XCTAssertEqual(try JavaBlockRegistry.names(dataVersion: 3466),try JavaBlockRegistry.names(dataVersion: 3465))
        XCTAssertThrowsError(try JavaBlockRegistry.names(dataVersion: 0))
        XCTAssertThrowsError(try JavaBlockRegistry.names(dataVersion: 5000))
    }
}
