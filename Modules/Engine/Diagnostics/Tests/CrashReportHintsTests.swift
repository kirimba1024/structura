import Diagnostics
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class CrashReportHintsTests: XCTestCase {
    func testRealReportExcerptsInheritTheAffectedLevelDimension() throws {
        let cases: [(String, BlockPosition, String, String)] = [
            ("forge-1.20.1-villager", .init(x: 16, y: 83, z: 182), "minecraft:overworld", "minecraft:villager"),
            ("neoforge-1.21.1-player", .init(x: 10, y: 72, z: 10), "minecraft:overworld", "minecraft:player"),
            ("forge-1.20.1-firebox", .init(x: -191, y: 69, z: 1774), "minecraft:overworld", "tfmg:firebox"),
            ("fabric-1.20.1-twilight", .init(x: -1551, y: 7, z: -5649), "twilightforest:twilight_forest", "twilightforest:chain_block"),
        ]
        for (name, position, dimension, identity) in cases {
            let file = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Fixtures"))
            let hints = try CrashReportHints.parse(String(contentsOf: file, encoding: .utf8))
            XCTAssertEqual(hints.count, 1, name)
            let hint = try XCTUnwrap(hints.first)
            XCTAssertEqual(hint.position, position, name)
            XCTAssertEqual(hint.dimension, dimension, name)
            XCTAssertEqual(hint.identity, identity, name)
            XCTAssertNil(hint.uuid)
        }
    }

    func testConflictingLevelDimensionsAreNotGuessedAndSectionDimensionWins() throws {
        let report =
            "-- Entity --\nLocation: 1,2,3\n-- Entity --\nDimension: mod:moon\nLocation: 4,5,6\n-- Affected level --\nLevel dimension: minecraft:overworld\n-- Affected level --\nLevel dimension: minecraft:the_nether"
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count, 2)
        XCTAssertNil(hints[0].dimension)
        XCTAssertEqual(hints[1].dimension, "mod:moon")
    }

    func testRepeatedLevelDimensionAppliesBeforeAndAfterEntitySectionsAndDeduplicates() throws {
        let report =
            "-- Affected level --\nLevel dimension: mod:moon\n-- Entity --\nLocation: 1,2,3\n-- Entity --\nDimension: mod:moon\nLocation: 1,2,3\n-- Affected level --\nLevel dimension: mod:moon"
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count, 1)
        XCTAssertEqual(hints.first?.dimension, "mod:moon")
    }

    func testLevelDimensionAfterTheLocationLimitStillApplies() throws {
        let report = (0..<300).map { "-- Entity --\nLocation: \($0),2,3" }.joined(separator: "\n") + "\n-- Affected level --\nLevel dimension: mod:moon"
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count, 256)
        XCTAssertTrue(hints.allSatisfy { $0.dimension == "mod:moon" })
    }

    func testUnknownLevelDimensionDoesNotBecomeAnInferredKnownDimension() throws {
        let report = "-- Entity --\nLocation: 1,2,3\n-- Affected level --\nLevel dimension: 0\n-- Affected level --\nLevel dimension: minecraft:overworld"
        XCTAssertNil(try CrashReportHints.parse(report).first?.dimension)
    }

    func testUnsupportedLocalDimensionRequiresExplicitChoiceInsteadOfReportFallback() throws {
        let unsupported = [
            "", "0", "unknown", "prefix minecraft:overworld", "minecraft:overworld trailing", "minecraft:overworld?",
            "minecraft:overworld minecraft:the_nether",
        ]
        for value in unsupported {
            for fields in ["Dimension: \(value)", "Dimension: \(value)\nEntity's dimension: mod:moon", "Entity's dimension: mod:moon\nDimension: \(value)"] {
                let report = "-- Entity --\n\(fields)\nLocation: 1,2,3\n-- Affected level --\nLevel dimension: minecraft:overworld"
                let hint = try XCTUnwrap(CrashReportHints.parse(report).first)
                XCTAssertNil(hint.dimension, fields)
                XCTAssertEqual(hint.position, .init(x: 1, y: 2, z: 3))
            }
        }
    }

    func testConflictingLocalDimensionsStayUnspecifiedRegardlessOfFieldOrder() throws {
        for fields in ["Dimension: mod:moon\nEntity's dimension: minecraft:the_nether", "Entity's dimension: minecraft:the_nether\nDimension: mod:moon"] {
            let report = "-- Entity --\n\(fields)\nLocation: 1,2,3\n-- Entity --\nLocation: 1,2,3\n-- Affected level --\nLevel dimension: minecraft:overworld"
            let hints = try CrashReportHints.parse(report)
            XCTAssertEqual(hints.count, 2)
            XCTAssertNil(hints.first?.dimension)
            XCTAssertEqual(hints.last?.dimension, "minecraft:overworld")
        }
        let repeated =
            "-- Entity --\nDimension: mod:moon\nEntity's dimension: mod:moon\nLevel dimension: mod:moon\nLocation: 1,2,3\n-- Affected level --\nLevel dimension: minecraft:overworld"
        XCTAssertEqual(try CrashReportHints.parse(repeated).first?.dimension, "mod:moon")
    }

    func testMalformedReportDimensionCannotSupplyADefault() throws {
        for value in [
            "", "0", "prefix minecraft:overworld", "minecraft:overworld trailing", "minecraft:overworld?", "minecraft:overworld minecraft:the_nether",
        ] {
            for fields in [
                "Level dimension: \(value)", "Level dimension: \(value)\nLevel dimension: minecraft:overworld",
                "Level dimension: minecraft:overworld\nLevel dimension: \(value)",
            ] {
                let report = "-- Entity --\nLocation: 1,2,3\n-- Affected level --\n\(fields)"
                XCTAssertNil(try CrashReportHints.parse(report).first?.dimension, fields)
            }
        }
    }

    func testCompleteCustomDimensionAcceptsWhitespaceAndSupportedFieldNames() throws {
        for name in ["Dimension", "Level dimension", "Entity's dimension"] {
            let report = "-- Entity --\nLocation: 1,2,3\n\(name): \t mod.v2:moon/north-1 \t\n-- Affected level --\nLevel dimension: minecraft:overworld"
            XCTAssertEqual(try CrashReportHints.parse(report).first?.dimension, "mod.v2:moon/north-1", name)
        }
    }

    func testUnspecifiedLocalDimensionDoesNotMergeWithInferredLocation() throws {
        let report = "-- Entity --\nDimension: 0\nLocation: 1,2,3\n-- Entity --\nLocation: 1,2,3\n-- Affected level --\nLevel dimension: minecraft:overworld"
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count, 2)
        XCTAssertNil(hints.first?.dimension)
        XCTAssertEqual(hints.last?.dimension, "minecraft:overworld")
    }

    func testLaterConflictingDimensionInLongSectionStillBlocksFallback() throws {
        let report =
            "-- Entity --\nDimension: mod:moon\n" + String(repeating: "Location: 1,2,3\n", count: 5000)
            + "Entity's dimension: minecraft:overworld\n-- Affected level --\nLevel dimension: minecraft:overworld"
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count, 1)
        XCTAssertNil(hints.first?.dimension)
    }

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
        XCTAssertEqual(hints.count, 2)
        XCTAssertEqual(hints.map(\.target), [.entity, .block])
        XCTAssertEqual(hints[0].position, .init(x: -3, y: 64, z: 7))
        XCTAssertEqual(hints[0].dimension, "mod:moon")
        XCTAssertEqual(hints[0].identity, "mod:cart")
        XCTAssertEqual(hints[0].uuid, EntityIdentity(.compound(["UUID": .ints([1, 2, 3, 4])]))?.uuid)
        XCTAssertTrue(hints[0].excerpt.contains("Exact location"))
        XCTAssertEqual(hints[1].dimension, "minecraft:overworld")
        XCTAssertEqual(hints[1].identity, "mod:machine")
    }

    func testUnrecognizedNumbersMissingDimensionAndOutOfRangeAreNotGuessed() throws {
        let report = """
            stack frame 1, 2, 3
            Block location: (30000001,10,4)
            Location: (12,2048,3)
            Entity's Exact location: -1.1, -64, 2
            """
        let hints = try CrashReportHints.parse(report)
        XCTAssertEqual(hints.count, 1)
        XCTAssertNil(hints[0].dimension)
        XCTAssertNil(hints[0].identity)
        XCTAssertEqual(hints[0].position.x, -2)
    }

    func testParserLimitsInputAndHonorsCancellation() throws {
        XCTAssertThrowsError(try CrashReportHints.parse(String(repeating: "x", count: (1 << 20) + 1)))
        XCTAssertThrowsError(try CrashReportHints.parse("Location: 1,2,3", check: { throw CancellationError() }))
    }

    func testLongSectionUsesLaterMetadataAndDeduplicatesRepeatedLocations() throws {
        let report =
            "-- Entity --\n" + String(repeating: "Entity's Block location: World: (-3,64,7), Section: (at 13,0,7)\n", count: 5000)
            + "Entity Type: minecraft:donkey\nDimension: minecraft:overworld\n"
        var checks = 0
        let result = try CrashReportHints.parse(report) { checks += 1 }
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].identity, "minecraft:donkey")
        XCTAssertEqual(result[0].dimension, "minecraft:overworld")
        XCTAssertGreaterThan(checks, 15)
    }
}
