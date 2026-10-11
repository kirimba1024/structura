import Voxel
import Meshing
import MapsCore
import WorldModel
import Diagnostics
@testable import WorldModel
import XCTest
@testable import Shell

final class CrashReportHintsTests: XCTestCase {
    func testExplicitLocationsKeepSectionIdentityDimensionUUIDAndEvidence() throws {
        let report = """
        -- Entity being ticked --
        Entity Type: mod:cart (mod.Cart)
        Entity UUID: 00000001-0000-0002-0000-000300000004
        Entity's dimension: mod:moon
        Entity's Exact location: -2.50, 64.00, 7.20
        Entity's Block location: (-3,64,7), Section: (at 13,0,7 in -1,4,0)
        -- Block entity being ticked --
        Name: mod:machine // mod.Machine
        Dimension: minecraft:overworld
        Block location: (24,-20,32)
        """
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count,2)
        XCTAssertEqual(hints[0].position,.init(x: -3,y: 64,z: 7))
        XCTAssertEqual(hints[0].dimension,"mod:moon"); XCTAssertEqual(hints[0].identity,"mod:cart")
        XCTAssertEqual(hints[0].uuid,EntityIdentity(.compound(["UUID":.ints([1,2,3,4])]))?.uuid)
        XCTAssertTrue(hints[0].excerpt.contains("Exact location"))
        XCTAssertEqual(hints[1].dimension,"minecraft:overworld"); XCTAssertEqual(hints[1].identity,"mod:machine")
    }

    func testUnrecognizedNumbersMissingDimensionAndOutOfRangeAreNotGuessed() throws {
        let report = """
        stack frame 1, 2, 3
        Block location: (30000001,10,4)
        Location: (12,2048,3)
        Entity's Exact location: -1.1, -64, 2
        """
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count,1); XCTAssertNil(hints[0].dimension); XCTAssertNil(hints[0].identity)
        XCTAssertEqual(hints[0].position.x,-2)
    }

    func testParserLimitsInputAndHonorsCancellation() throws {
        XCTAssertThrowsError(try CrashReportHints.parse(String(repeating: "x",count: (1 << 20)+1)))
        XCTAssertThrowsError(try CrashReportHints.parse("Location: 1,2,3",check: { throw CancellationError() }))
    }

    func testLongSectionUsesLaterMetadataAndDeduplicatesRepeatedLocations() throws {
        let report = "-- Entity --\n"+String(repeating: "Entity's Block location: World: (-3,64,7), Section: (at 13,0,7)\n",count: 5000)+"Entity Type: minecraft:donkey\nDimension: minecraft:overworld\n"
        var checks = 0
        let result = try CrashReportHints.parse(report) { checks += 1 }
        XCTAssertEqual(result.count,1); XCTAssertEqual(result[0].identity,"minecraft:donkey")
        XCTAssertEqual(result[0].dimension,"minecraft:overworld")
        XCTAssertGreaterThan(checks,15)
    }
}
