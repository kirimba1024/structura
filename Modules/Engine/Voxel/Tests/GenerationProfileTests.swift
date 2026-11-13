import Voxel
import XCTest

final class GenerationProfileTests: XCTestCase {
    func testDomeIgnoresGroundOnlyValuesBeforeValidatingItsActiveInputs() throws {
        let defaults = GenerationProfile()
        var profile = defaults
        profile.bulge = .min
        profile.soil = .max
        XCTAssertEqual(try profile.applicable(to: .dome), defaults)
        XCTAssertThrowsError(try profile.applicable(to: .ground))
        XCTAssertEqual(profile.bulge, .min)
        XCTAssertEqual(profile.soil, .max)
    }

    func testOneShellIgnoresTheStoredGapAndTwoShellsValidateIt() throws {
        for generator in StructureGenerator.allCases {
            var profile = GenerationProfile()
            profile.glassGap = .min
            XCTAssertEqual(try profile.applicable(to: generator), GenerationProfile())
            XCTAssertEqual(profile.glassGap, .min)
            profile.glassLayers = 2
            XCTAssertThrowsError(try profile.applicable(to: generator))
            profile.glassGap = 4
            XCTAssertEqual(try profile.applicable(to: generator).shellExtent, 6)
        }
    }

    func testEveryActiveDomeInputStillValidatesItsBounds() {
        for key in [\GenerationProfile.depth, \.rim, \.clearance, \.glassThickness, \.glassLayers] {
            for value in [Int.min, Int.max] {
                var profile = GenerationProfile()
                profile[keyPath: key] = value
                XCTAssertThrowsError(try profile.applicable(to: .dome))
            }
        }
    }
}
