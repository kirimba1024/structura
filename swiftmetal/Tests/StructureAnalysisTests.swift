import XCTest
@testable import Structura

final class StructureAnalysisTests: XCTestCase {
    private func report(_ relative: String) throws -> StructureAnalysisReport {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(relative)
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Canonical structures are not checked out") }
        return try StructureAnalysis.report(StructureFormat.read(file),path: relative)
    }

    func testMatchesTheLegacyAnalyzerOnCanonicalStructures() throws {
        let boat = try report("canonical/schematics-structpro/Water/[AManofKent]Fishingboat.nbt")
        XCTAssertEqual(boat.summary,"22x16x33 | 1 floor(s) | 6 room(s) | other 82.8%, wood 14.0% | grid-aligned | 4 door(s) | light coverage 100%")
        XCTAssertEqual([boat.blockCount,boat.paletteSize,boat.components,boat.roomCount,boat.floorCount],[3413,97,1,6,1])
        XCTAssertEqual(boat.roomSizes,[9,4,4,3,1,1])
        XCTAssertEqual([boat.paletteEntropyBits,boat.compressionRatio,boat.mirrorSymmetryX,boat.footprintElongation,boat.footprintAxisDeg],[2.197,0.148,0.561,1.51,2.3])
        XCTAssertEqual(boat.verticalProfile,"██▇▆▂▂▁▁▁       ")
        let inn = try report("canonical/schematics-structpro/Village/MedivalTown/Stone/[Jdog18]BlueWolfInn.nbt")
        XCTAssertEqual(inn.summary,"24x26x22 | 2 floor(s) | 10 room(s) | nature 41.7%, stone 25.5% | rotated 5.6 deg | 6 door(s) | light coverage 100% | 1 warning(s)")
        XCTAssertEqual(inn.roomSizes,[197,181,111,101,8,6,4,4])
        XCTAssertEqual(inn.materialFamilies.entries.map(\.name),["nature","stone","wood","other","functional","glass","metal"])
        let dome = try report("canonical/schematics-structpro/Underground/[Mattkpc]UndergroundMirrorDome.nbt")
        XCTAssertEqual(dome.summary,"33x56x27 | 1 floor(s) | 2 room(s) | nature 55.1%, stone 32.6% | grid-aligned | 0 door(s) | light coverage 72% | 1 warning(s)")
        XCTAssertEqual(dome.footprintAxisDeg,0); XCTAssertEqual(dome.lightCoverage,0.7157); XCTAssertEqual(dome.roomSizes,[11179,826])
        XCTAssertEqual(dome.verticalProfile,"█▄█▄▄█▄█▄▄▇▄▇▄▄█▄▇▃▂▄▂▄▂▂▄▂▄▂▂▄▂▄▂▂▅▃▇▄▄")
        XCTAssertTrue(boat.text.hasPrefix("summary               : 22x16x33 | 1 floor(s)"))
        XCTAssertTrue(boat.text.contains("natural_terrain_fraction: 0.0\n"))
        XCTAssertTrue(boat.text.hasSuffix("warnings: none\n"))
    }

    func testFloorPeaksFollowScipyProminence() {
        XCTAssertEqual(StructureAnalysis.peaks([0,5,5,5,1,3,0]),[2,5])
        XCTAssertEqual(StructureAnalysis.prominence([0,5,5,5,1,3,0],peak: 5),2)
        XCTAssertEqual(StructureAnalysis.floorCount([0: 10,1: 1,2: 9,3: 1]),1)
        XCTAssertEqual(StructureAnalysis.floorCount([0: 1,1: 10,2: 1,3: 9,4: 1]),2)
        XCTAssertEqual(StructureAnalysis.floorCount([0: 10,1: 9,2: 10]),1)
        XCTAssertEqual(StructureAnalysis.floorCount([4: 3]),1)
        XCTAssertEqual(StructureAnalysis.floorCount([:]),0)
    }
}
