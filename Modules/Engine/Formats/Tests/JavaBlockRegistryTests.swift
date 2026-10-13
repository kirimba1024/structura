import XCTest
@testable import Formats

final class JavaBlockRegistryTests: XCTestCase {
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
