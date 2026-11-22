import Formats
import WorldModel
import XCTest

final class JavaBlockLightTests: XCTestCase {
    func testNativeOpacityAndEmissionRespectPropertiesAcrossVersions() throws {
        for version in [3700, 3837, 3955] {
            for (name, opacity, emission) in [
                ("air", 0, 0), ("stone", 15, 0), ("sand", 15, 0), ("glass", 0, 0), ("water", 1, 0), ("oak_leaves", 1, 0),
                ("ice", 1, 0), ("torch", 0, 14), ("glowstone", 15, 15), ("redstone_lamp[lit=false]", 15, 0),
                ("redstone_lamp[lit=true]", 15, 15), ("light[level=3]", 0, 3),
                ("stone_slab[type=bottom,waterlogged=false]", 0, 0), ("stone_slab[type=bottom,waterlogged=true]", 1, 0),
            ] {
                let properties = try JavaBlockLight.properties(BlockCatalog.resolve(name), dataVersion: version)
                XCTAssertEqual(Int(properties.opacity), opacity, "\(version) \(name)")
                XCTAssertEqual(Int(properties.emission), emission, "\(version) \(name)")
            }
        }
    }

    func testNativePartialFacesCloseOnlyTheirActualSharedOpening() throws {
        for version in [3700, 3837, 3955] {
            let air = try JavaBlockLight.properties(.air, dataVersion: version)
            let bottom = try JavaBlockLight.properties(BlockCatalog.resolve("stone_slab[type=bottom]"), dataVersion: version)
            let top = try JavaBlockLight.properties(BlockCatalog.resolve("stone_slab[type=top]"), dataVersion: version)
            XCTAssertTrue(bottom.occludes(air, towards: .down))
            XCTAssertFalse(bottom.occludes(air, towards: .up))
            XCTAssertTrue(top.occludes(air, towards: .up))
            XCTAssertFalse(top.occludes(air, towards: .down))
            for direction in BlockDirection.horizontal {
                XCTAssertTrue(bottom.occludes(top, towards: direction))
                XCTAssertTrue(top.occludes(bottom, towards: direction))
                XCTAssertFalse(bottom.occludes(bottom, towards: direction))
                XCTAssertFalse(top.occludes(top, towards: direction))
            }
            XCTAssertTrue(air.transmitsAtLeast(as: bottom))
            XCTAssertFalse(bottom.transmitsAtLeast(as: air))
        }
    }

    func testUnknownStatesAndVersionsDoNotBecomeTransparentOrNonEmitting() throws {
        XCTAssertThrowsError(try JavaBlockLight.properties(.air, dataVersion: 1))
        for input in ["example:lamp", "light[level=16]", "stone[unknown=true]", "stone_slab[type=missing]"] {
            XCTAssertThrowsError(try JavaBlockLight.properties(BlockCatalog.resolve(input), dataVersion: 3955))
        }
    }
}
