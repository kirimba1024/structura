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

    func testNativeLuminanceDependsOnTheCompleteStateAndSharesTheSupportProfile() throws {
        for version in [3700, 3837, 3955] {
            for (input, expected) in [
                ("stone", 0), ("sea_lantern", 15), ("redstone_lamp[lit=false]", 0), ("redstone_lamp[lit=true]", 15),
                ("redstone_torch[lit=false]", 0), ("redstone_torch[lit=true]", 7), ("light[level=3]", 3), ("light[level=12]", 12),
            ] {
                let state = try BlockCatalog.resolve(input)
                let properties = try JavaBlockSupport.renderProperties(state, dataVersion: version)
                XCTAssertEqual(Int(properties.luminance), expected, "\(version) \(input)")
                XCTAssertEqual(properties.solid, try JavaBlockSupport.isSolid(state, dataVersion: version))
            }
        }
        XCTAssertThrowsError(try JavaBlockSupport.renderProperties(BlockState(name: "example:stone", properties: [:]), dataVersion: 3955))
        XCTAssertThrowsError(try JavaBlockSupport.renderProperties(BlockCatalog.resolve("light[level=16]"), dataVersion: 3955))
        XCTAssertThrowsError(try JavaBlockSupport.renderProperties(BlockCatalog.resolve("stone"), dataVersion: 1))
    }

    func testUnknownVersionsBlocksAndPropertiesCannotBecomeAnEmptySupport() throws {
        for state in [BlockState(name: "example:unknown", properties: [:]), BlockState(name: "minecraft:stone", properties: ["unexpected": "true"])] {
            XCTAssertThrowsError(try JavaBlockSupport.supports(state, face: .up, dataVersion: 3955))
            XCTAssertThrowsError(try JavaBlockSupport.canAttach(to: state, face: .up, dataVersion: 3955))
        }
        XCTAssertThrowsError(try JavaBlockSupport.supports(BlockCatalog.resolve("stone"), face: .up, dataVersion: 1))
    }
}
