import Assets
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class StructureAnalysisTests: XCTestCase {
    private func report(_ relative: String) throws -> StructureAnalysisReport {
        let file = try TestResources.repositoryURL(relative)
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Canonical structures are not checked out") }
        let source = try StructureFormat.read(file)
        let report = try StructureAnalysis.report(source, path: relative)
        XCTAssertEqual(report.roomSizes, Array(try SpatialAnalysis.report(source).enclosedAirVolumes.prefix(8)))
        let summary = try SelectionAnalysis.summary(source)
        XCTAssertEqual(summary.structure.summary, report.summary)
        XCTAssertEqual(summary.structure.warnings, report.warnings)
        return report
    }

    func testShortAnalysisKeepsTheVisibleFullReportValues() throws {
        for modules in [1, 2, 4] {
            let fixture = AnalysisFixture(modules: modules)
            for variant in 0..<4 {
                var indices = fixture.value.indices
                if variant == 1 { indices[1 + 3 * fixture.value.size.x + 3 * fixture.value.size.x * 7] = BlockClipboard.omitted }
                if variant >= 2 { indices = [UInt32](repeating: variant == 2 ? 0 : BlockClipboard.omitted, count: indices.count) }
                let source = BlockClipboard(
                    dataVersion: 3955, size: fixture.value.size, palette: fixture.value.palette, indices: indices, objects: [],
                    entities: [.compound(["id": .string("mod:creature"), "Pos": .list(type: 6, [.double(1), .double(1), .double(1)])])])
                try verifySummary(source, guide: fixture.guide)
            }
        }
        let palette: [BlockState] = [
            .air, .init(name: "minecraft:oak_door", properties: ["half": "lower", "facing": "north"]),
            .init(name: "minecraft:oak_door", properties: ["half": "upper", "facing": "north"]),
            .init(name: "minecraft:oak_log", properties: ["axis": "x"]), .init(name: "minecraft:oak_log", properties: ["axis": "y"]),
            .init(name: "minecraft:bedrock", properties: [:]),
        ]
        var indices = [UInt32](repeating: 0, count: 27)
        indices[1] = 1
        indices[10] = 2
        indices[0] = 3
        indices[26] = 4
        indices[3] = 5
        indices[4] = BlockClipboard.omitted
        try verifySummary(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 3), palette: palette, indices: indices, objects: []), guide: nil)
    }

    private func verifySummary(_ source: BlockClipboard, guide: ResourceGuide?) throws {
        let full = try SelectionAnalysis.report(source, guide: guide)
        let short = try SelectionAnalysis.summary(source, guide: guide)
        XCTAssertEqual(short.structure.summary, full.structure.summary)
        XCTAssertEqual(short.structure.warnings, full.structure.warnings)
        XCTAssertEqual(short.structure.occupiedCells, full.spatial.occupiedCells)
        XCTAssertEqual(short.connectedComponents, full.spatial.connectedComponents)
        XCTAssertEqual(short.enclosedAirSpaces, full.spatial.enclosedAirVolumes.count)
        XCTAssertEqual(short.entityRoots, full.spatial.entityRoots)
        var materials: [String: Int] = [:]
        for (identity, count) in full.spatial.materials {
            let name = String(identity.split(separator: "[")[0])
            if !BlockState(name: name, properties: [:]).isAir { materials[name, default: 0] += count }
        }
        XCTAssertEqual(short.structure.materials, materials)
        XCTAssertEqual(short.placement.omittedDoorApproaches, full.spatial.placement.omittedDoorApproaches)
        XCTAssertEqual(short.placement.enclosedOmittedVolumes, full.spatial.placement.enclosedOmittedVolumes)
        XCTAssertEqual(short.placement.blockedDoorApproaches, full.spatial.placement.blockedDoorApproaches)
        XCTAssertEqual(short.placement.doors, full.spatial.placement.doors)
    }

    func testCanonicalGeometryAndRevisedMaterialFamilies() throws {
        let boat = try report("fixtures/schematics-structpro/Water/[AManofKent]Fishingboat.nbt")
        XCTAssertEqual(
            boat.summary, "22x16x33 | 1 floor(s) | 0 enclosed air space(s) | other 82.4%, wood 14.4% | grid-aligned | 4 door(s) | light proximity 100%")
        XCTAssertEqual([boat.blockCount, boat.paletteSize, boat.components, boat.roomCount, boat.floorCount], [3413, 97, 1, 0, 1])
        XCTAssertEqual(boat.roomSizes, [])
        XCTAssertEqual(
            [boat.paletteEntropyBits, boat.compressionRatio, boat.mirrorSymmetryX, boat.footprintElongation, boat.footprintAxisDeg],
            [2.197, 0.148, 0.561, 1.51, 2.3])
        XCTAssertEqual(boat.verticalProfile, "██▇▆▂▂▁▁▁       ")
        let inn = try report("fixtures/schematics-structpro/Village/MedivalTown/Stone/[Jdog18]BlueWolfInn.nbt")
        XCTAssertEqual(
            inn.summary,
            "24x26x22 | 2 floor(s) | 0 enclosed air space(s) | nature 42.2%, stone 25.5% | rotated 5.6 deg | 6 door(s) | light proximity 100% | 1 warning(s)")
        XCTAssertEqual(inn.roomSizes, [])
        XCTAssertEqual(inn.materialFamilies.entries.map(\.name), ["nature", "stone", "wood", "other", "functional", "glass", "metal"])
        let dome = try report("fixtures/schematics-structpro/Underground/[Mattkpc]UndergroundMirrorDome.nbt")
        XCTAssertEqual(
            dome.summary,
            "33x56x27 | 1 floor(s) | 1 enclosed air space(s) | nature 55.1%, stone 32.6% | grid-aligned | 0 door(s) | light proximity 72% | 1 warning(s)")
        XCTAssertEqual(dome.footprintAxisDeg, 0)
        XCTAssertEqual(dome.lightCoverage, 0.7157)
        XCTAssertEqual(dome.roomSizes, [826])
        XCTAssertEqual(dome.verticalProfile, "█▄█▄▄█▄█▄▄▇▄▇▄▄█▄▇▃▂▄▂▄▂▂▄▂▄▂▂▄▂▄▂▂▅▃▇▄▄")
        XCTAssertEqual(boat.warnings, [])
        XCTAssertEqual(inn.warnings.count, 1)
    }

    func testFloorPeaksFollowScipyProminence() {
        XCTAssertEqual(StructureAnalysis.peaks([0, 5, 5, 5, 1, 3, 0]), [2, 5])
        XCTAssertEqual(StructureAnalysis.prominence([0, 5, 5, 5, 1, 3, 0], peak: 5), 2)
        XCTAssertEqual(StructureAnalysis.floorCount([0: 10, 1: 1, 2: 9, 3: 1]), 1)
        XCTAssertEqual(StructureAnalysis.floorCount([0: 1, 1: 10, 2: 1, 3: 9, 4: 1]), 2)
        XCTAssertEqual(StructureAnalysis.floorCount([0: 10, 1: 9, 2: 10]), 1)
        XCTAssertEqual(StructureAnalysis.floorCount([4: 3]), 1)
        XCTAssertEqual(StructureAnalysis.floorCount([:]), 0)
    }

    func testTaggedGroundLeavesAndLogsAcrossScales() throws {
        for modules in [1, 2, 4] {
            let fixture = AnalysisFixture(modules: modules)
            let result = try SelectionAnalysis.report(fixture.value, guide: fixture.guide)
            fixture.verify(result)
            let untagged = try SelectionAnalysis.report(fixture.value)
            XCTAssertEqual(untagged.structure.naturalTerrainFraction, 0)
            XCTAssertNil(untagged.structure.terrainProfile)
            XCTAssertEqual(untagged.spatial.aesthetics.leaves, 0)
            XCTAssertEqual(untagged.spatial.aesthetics.logs, 0)
        }
    }

    func testOnlyEnclosedKnownAirCountsAndOmittedHoleOpensIt() throws {
        let fixture = AnalysisFixture(modules: 1)
        func source(_ indices: [UInt32]) -> BlockClipboard {
            BlockClipboard(dataVersion: fixture.value.dataVersion, size: fixture.value.size, palette: fixture.value.palette, indices: indices, objects: [])
        }
        var indices = fixture.value.indices
        var result = try SelectionAnalysis.report(source(indices), guide: fixture.guide)
        XCTAssertEqual(result.structure.roomSizes, [27])
        XCTAssertEqual(result.spatial.enclosedAirVolumes, [27])
        indices[1 + 3 * 7 + 3 * 49] = BlockClipboard.omitted
        result = try SelectionAnalysis.report(source(indices), guide: fixture.guide)
        XCTAssertEqual(result.structure.roomCount, 0)
        XCTAssertTrue(result.spatial.enclosedAirVolumes.isEmpty)
        indices = [UInt32](repeating: 0, count: 343)
        XCTAssertEqual(try SelectionAnalysis.report(source(indices)).structure.roomCount, 0)
        indices = [UInt32](repeating: BlockClipboard.omitted, count: 343)
        result = try SelectionAnalysis.report(source(indices))
        XCTAssertEqual(result.structure.roomCount, 0)
        XCTAssertEqual(result.structure.blockCount, 0)
        XCTAssertEqual(result.structure.lightCoverage, 0)
        XCTAssertEqual(result.spatial.knownCells, 0)
    }

    func testSolidDiagonalAndAirDiagonalKeepTheirDifferentConnectivity() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var diagonal = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [.air, stone], indices: [1, 0, 0, 0, 0, 0, 0, 1], objects: [])
        let solid = try SelectionAnalysis.report(diagonal)
        XCTAssertEqual(solid.structure.components, 1)
        XCTAssertEqual(solid.structure.mainComponentSize, 2)
        XCTAssertEqual(solid.spatial.connectedComponents, 2)
        var indices = [UInt32](repeating: 1, count: 64)
        for i in [0, 21, 42] { indices[i] = 0 }
        diagonal = BlockClipboard(dataVersion: 3955, size: SIMD3(4, 4, 4), palette: [.air, stone], indices: indices, objects: [])
        let air = try SelectionAnalysis.report(diagonal)
        XCTAssertEqual(air.structure.roomSizes, [1, 1])
        XCTAssertEqual(air.spatial.enclosedAirVolumes, [1, 1])
    }

    func testNaturalProfileAndTimberDoNotUseNamespaceLookalikesOrCropStems() throws {
        let palette = [
            "minecraft:deepslate", "minecraft:basalt", "minecraft:bedrock", "mod:stone", "mod:oak_leaves",
            "mod:oak_log", "minecraft:melon_stem", "minecraft:warped_hyphae",
        ].map { BlockState(name: $0, properties: [:]) }
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 8, 1), palette: palette, indices: Array(0..<8), objects: [])
        let result = try SelectionAnalysis.report(source)
        XCTAssertEqual(result.structure.naturalTerrainFraction, 0.25)
        XCTAssertEqual(result.structure.bedrockFraction, 0.125)
        XCTAssertEqual(result.structure.terrainProfile?.blockCount, 2)
        XCTAssertEqual(result.structure.terrainProfile?.minY, 0)
        XCTAssertEqual(result.structure.terrainProfile?.maxY, 1)
        XCTAssertEqual(result.spatial.aesthetics.leaves, 0)
        XCTAssertEqual(result.spatial.aesthetics.logs, 1)
    }

    func testInactiveLightDoesNotCoverAirAndReportDefinesTheHeuristic() throws {
        let unlit = try BlockCatalog.resolve("redstone_lamp[lit=false]")
        var source = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air, unlit], indices: [1, 0], objects: [])
        var result = try SelectionAnalysis.report(source)
        XCTAssertEqual(result.structure.lightSourceCount, 0)
        XCTAssertEqual(result.structure.lightCoverage, 0)
        source = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: [.air, try BlockCatalog.resolve("redstone_lamp[lit=true]")], indices: source.indices,
            objects: [])
        result = try SelectionAnalysis.report(source)
        XCTAssertEqual(result.structure.lightSourceCount, 1)
        XCTAssertEqual(result.structure.lightCoverage, 1)
        let data = try JSONEncoder().encode(result)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let structure = try XCTUnwrap(json["structure"] as? [String: Any])
        XCTAssertTrue((structure["connectivity"] as? String)?.contains("26 touching") == true)
        XCTAssertTrue((structure["light_coverage_metric"] as? String)?.contains("ignores occlusion") == true)
    }
}

struct AnalysisFixture {
    let value: BlockClipboard
    let modules: Int
    let guide = ResourceGuide(entries: [
        .init(id: "mod:rock", name: "Rock", kinds: ["block"], description: "", tags: ["minecraft:base_stone_overworld"], properties: [:]),
        .init(id: "mod:canopy", name: "Canopy", kinds: ["block"], description: "", tags: ["minecraft:leaves"], properties: [:]),
        .init(id: "mod:timber", name: "Timber", kinds: ["block"], description: "", tags: ["minecraft:logs"], properties: [:]),
    ])

    init(modules: Int) {
        self.modules = modules
        let width = modules * 7
        let palette: [BlockState] = [
            .air, .init(name: "mod:rock", properties: [:]), .init(name: "mod:canopy", properties: [:]),
            .init(name: "mod:timber", properties: [:]), .init(name: "minecraft:redstone_lamp", properties: ["lit": "true"]),
            .init(name: "minecraft:redstone_lamp", properties: ["lit": "false"]),
        ]
        var indices = [UInt32](repeating: 0, count: width * 49)
        for module in 0..<modules {
            for y in 1...5 {
                for z in 1...5 {
                    for x in 1...5 {
                        if x == 1 || x == 5 || y == 1 || y == 5 || z == 1 || z == 5 {
                            indices[module * 7 + x + z * width + y * width * 7] = 1
                        }
                    }
                }
            }
            indices[module * 7 + 1 + width + width * 7] = 2
            indices[module * 7 + 5 + width + width * 7] = 3
            indices[module * 7 + 3 + 3 * width + width * 7] = 4
            indices[module * 7 + 3 + 3 * width + 5 * width * 7] = 5
        }
        value = BlockClipboard(dataVersion: 3955, size: SIMD3(width, 7, 7), palette: palette, indices: indices, objects: [])
    }

    func verify(_ report: SelectionAnalysis) {
        XCTAssertEqual(report.spatial.knownCells, 343 * modules)
        XCTAssertEqual(report.spatial.occupiedCells, 98 * modules)
        XCTAssertEqual(report.spatial.connectedComponents, modules)
        XCTAssertEqual(report.structure.components, modules)
        XCTAssertEqual(report.structure.roomCount, modules)
        XCTAssertEqual(report.spatial.enclosedAirVolumes, [Int](repeating: 27, count: modules))
        XCTAssertEqual(report.structure.roomSizes, [Int](repeating: 27, count: min(8, modules)))
        XCTAssertEqual(report.structure.naturalTerrainFraction, 0.9592)
        XCTAssertEqual(report.structure.terrainProfile?.blockCount, 94 * modules)
        XCTAssertEqual(report.spatial.aesthetics.leaves, modules)
        XCTAssertEqual(report.spatial.aesthetics.logs, modules)
        XCTAssertEqual(report.structure.lightSourceCount, modules)
        var covered = 0
        var air = 0
        for y in 0..<7 {
            for z in 0..<7 {
                for x in 0..<value.size.x {
                    guard value.indices[x + z * value.size.x + y * value.size.x * 7] == 0 else { continue }
                    air += 1
                    if (0..<modules).contains(where: { module in
                        let dx = x - (module * 7 + 3)
                        let dy = y - 1
                        let dz = z - 3
                        return dx * dx + dy * dy + dz * dz <= 49
                    }) {
                        covered += 1
                    }
                }
            }
        }
        XCTAssertEqual(report.structure.lightCoverage, Double(covered) / Double(air), accuracy: 0.00005)
    }
}
