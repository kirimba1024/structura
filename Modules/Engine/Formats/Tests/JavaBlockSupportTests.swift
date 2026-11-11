import Formats
import WorldModel
import XCTest

final class JavaBlockSupportTests: XCTestCase {
    func testNativeSupportFacesKeepSlabFenceAndGlassSemanticsAcrossSchemas() throws {
        for version in [3700, 3837, 3955] {
            let stone = try BlockCatalog.resolve("stone")
            let air = BlockState.air
            let glass = try BlockCatalog.resolve("glass")
            let top = try BlockCatalog.resolve("stone_slab[type=top]")
            let bottom = try BlockCatalog.resolve("stone_slab[type=bottom]")
            let fence = try BlockCatalog.resolve("oak_fence")
            for direction in BlockDirection.faces {
                XCTAssertTrue(try JavaBlockSupport.supports(stone, face: direction, dataVersion: version))
                XCTAssertFalse(try JavaBlockSupport.supports(air, face: direction, dataVersion: version))
                XCTAssertTrue(try JavaBlockSupport.canAttach(to: glass, face: direction, dataVersion: version))
            }
            XCTAssertTrue(try JavaBlockSupport.supports(top, face: .up, dataVersion: version))
            XCTAssertFalse(try JavaBlockSupport.supports(bottom, face: .up, dataVersion: version))
            XCTAssertTrue(try JavaBlockSupport.supports(fence, face: .up, center: true, dataVersion: version))
            XCTAssertFalse(try JavaBlockSupport.supports(fence, face: .up, dataVersion: version))
            XCTAssertTrue(try JavaBlockSupport.isSolid(glass, dataVersion: version))
            XCTAssertFalse(try JavaBlockSupport.isOpaque(glass, dataVersion: version))
            XCTAssertTrue(try JavaBlockSupport.isLiquid(BlockCatalog.resolve("water"), dataVersion: version))
        }
    }

    func testUnknownVersionsBlocksAndPropertiesCannotBecomeAnEmptySupport() throws {
        for state in [BlockState(name: "example:unknown", properties: [:]), BlockState(name: "minecraft:stone", properties: ["unexpected": "true"])] {
            XCTAssertThrowsError(try JavaBlockSupport.supports(state, face: .up, dataVersion: 3955))
            XCTAssertThrowsError(try JavaBlockSupport.canAttach(to: state, face: .up, dataVersion: 3955))
        }
        XCTAssertThrowsError(try JavaBlockSupport.supports(BlockCatalog.resolve("stone"), face: .up, dataVersion: 1))
    }
}
