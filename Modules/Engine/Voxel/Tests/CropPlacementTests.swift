import Formats
import Voxel
import WorldModel
import XCTest

final class CropPlacementTests: XCTestCase {
    private let point = BlockPosition(x: 15, y: 16, z: 15)
    private let dirtSoils = ["dirt", "grass_block", "podzol", "coarse_dirt", "mycelium", "rooted_dirt", "moss_block", "mud", "muddy_mangrove_roots"]

    func testGroundPlantsUseKnownDirtTagOrFarmlandWhileExactFillKeepsOtherSoils() throws {
        let below = point + SIMD3(0, -1, 0)
        let soils = dirtSoils + ["farmland[moisture=7]"]
        let saplings = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "cherry"].flatMap { name in
            (0...1).map { "\(name)_sapling[stage=\($0)]" }
        }
        let flowers = [
            "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "red_tulip", "orange_tulip", "white_tulip", "pink_tulip", "oxeye_daisy",
            "cornflower", "lily_of_the_valley", "torchflower", "short_grass", "fern",
        ]
        let pairs = ["sunflower", "lilac", "rose_bush", "peony", "tall_grass", "large_fern", "pitcher_plant"].map { "\($0)[half=lower]" }
        let plants = (0...3).map { "sweet_berry_bush[age=\($0)]" } + saplings + flowers + pairs
        for version in [3700, 3837, 3955] {
            for plant in plants {
                let edit = try paint(plant)
                let cells = pairs.contains(plant) ? 2 : 1
                for soil in soils {
                    let source = try column([below: BlockCatalog.resolve(soil)], version: version)
                    XCTAssertEqual(
                        try BlockFill.changes(in: source, edit: edit).reduce(0) { $0 + $1.changedCells.count }, cells, "\(plant), \(soil), \(version)")
                }
                for soil in ["stone", "sand", "soul_sand", "soul_soil"] {
                    let source = try column([below: BlockCatalog.resolve(soil)], version: version)
                    XCTAssertThrowsError(try BlockFill.changes(in: source, edit: edit), "\(plant), \(soil), \(version)")
                    var exact = edit
                    exact = try exact.updatingConnections(false)
                    XCTAssertEqual(try BlockFill.changes(in: source, edit: exact).reduce(0) { $0 + $1.changedCells.count }, cells)
                }
            }
        }
        let unknown = try column([below: BlockCatalog.resolve("dirt")], version: 3465)
        for plant in ["sweet_berry_bush", "dandelion", "oak_sapling", "sunflower"] {
            XCTAssertThrowsError(try BlockFill.changes(in: unknown, edit: paint(plant)), plant)
        }
    }

    func testStemAndTorchflowerCropsNeedKnownFarmlandAtEveryAge() throws {
        let below = point + SIMD3(0, -1, 0)
        for version in [3700, 3837, 3955] {
            for (name, maximumAge) in [("pumpkin_stem", 7), ("melon_stem", 7), ("torchflower_crop", 1)] {
                for age in 0...maximumAge {
                    var edit = try paint("\(name)[age=\(age)]")
                    let valid = try column([below: BlockCatalog.resolve("farmland[moisture=7]")], version: version)
                    XCTAssertEqual(try BlockFill.changes(in: valid, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 1)
                    for soil in ["dirt", "grass_block", "sand", "soul_sand", "soul_soil", "stone"] {
                        let invalid = try column([below: BlockCatalog.resolve(soil)], version: version)
                        XCTAssertThrowsError(try BlockFill.changes(in: invalid, edit: edit), "\(name), age \(age), \(soil), \(version)")
                        edit = try edit.updatingConnections(false)
                        XCTAssertEqual(try BlockFill.changes(in: invalid, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 1)
                        edit = try edit.updatingConnections(true)
                    }
                }
            }
        }
        let unknown = try column([below: BlockCatalog.resolve("farmland")], version: 3465)
        for name in ["pumpkin_stem", "melon_stem", "torchflower_crop"] {
            XCTAssertThrowsError(try BlockFill.changes(in: unknown, edit: paint(name)))
        }
    }

    func testDeadBushAndWitherRoseKeepTheirDistinctKnownSoils() throws {
        let below = point + SIMD3(0, -1, 0)
        let terracotta = try BlockCatalog.shared.get().blocks.keys.filter {
            ($0 == "minecraft:terracotta" || $0.hasSuffix("_terracotta")) && !$0.hasSuffix("_glazed_terracotta")
        }.sorted()
        XCTAssertEqual(terracotta.count, 17)
        let dry = Set(dirtSoils + ["sand", "red_sand"] + terracotta)
        let rose = Set(dirtSoils + ["farmland[moisture=7]", "netherrack", "soul_sand", "soul_soil"])
        let soils = dry.union(rose).union(["stone", "red_glazed_terracotta", "clay", "gravel"])
        for version in [3700, 3837, 3955] {
            for (plant, supported) in [("dead_bush", dry), ("wither_rose", rose)] {
                for soil in soils {
                    let source = try column([below: BlockCatalog.resolve(soil)], version: version)
                    var edit = try paint(plant)
                    if supported.contains(soil) {
                        XCTAssertEqual(try BlockFill.changes(in: source, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 1)
                    } else {
                        XCTAssertThrowsError(try BlockFill.changes(in: source, edit: edit), "\(plant), \(soil), \(version)")
                        edit = try edit.updatingConnections(false)
                        XCTAssertEqual(try BlockFill.changes(in: source, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 1)
                    }
                }
            }
        }
        let unknown = try column([below: BlockCatalog.resolve("dirt")], version: 3465)
        for name in ["dead_bush", "wither_rose"] {
            XCTAssertThrowsError(try BlockFill.changes(in: unknown, edit: paint(name)))
        }
    }

    func testManualCropPaintRejectsStoneWhileExactFillKeepsItsChosenState() throws {
        let source = try column([point + SIMD3(0, -1, 0): BlockCatalog.resolve("stone")])
        for name in ["wheat", "carrots", "potatoes", "beetroots", "pitcher_crop[age=0]"] {
            var edit = try paint(name)
            XCTAssertThrowsError(try BlockFill.changes(in: source, edit: edit), name)
            edit = try edit.updatingConnections(false)
            XCTAssertEqual(try BlockFill.changes(in: source, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 1)
        }
    }

    func testKnownFarmlandAcceptsCropsAcrossSectionsAndSupportedSchemas() throws {
        let soil = point + SIMD3(0, -1, 0)
        for version in [3700, 3837, 3955] {
            for name in ["wheat[age=7]", "carrots[age=7]", "potatoes[age=7]", "beetroots[age=3]", "pitcher_crop[age=0]"] {
                let source = try column([soil: BlockCatalog.resolve("farmland[moisture=7]")], version: version)
                let changes = try BlockFill.changes(in: source, edit: paint(name))
                XCTAssertEqual(changes.reduce(0) { $0 + $1.changedCells.count }, 1)
                XCTAssertEqual(changes.first?.page.state(15, 0, 15), try BlockCatalog.resolve(name))
            }
        }
    }

    func testNetherWartUsesOnlyKnownSoulSandAtEveryAge() throws {
        let soil = point + SIMD3(0, -1, 0)
        for version in [3700, 3837, 3955] {
            for age in 0...3 {
                let request = try paint("nether_wart[age=\(age)]")
                let valid = try column([soil: BlockCatalog.resolve("soul_sand")], version: version)
                XCTAssertEqual(try BlockFill.changes(in: valid, edit: request).reduce(0) { $0 + $1.changedCells.count }, 1)
                for name in ["stone", "soul_soil", "farmland"] {
                    let invalid = try column([soil: BlockCatalog.resolve(name)], version: version)
                    XCTAssertThrowsError(try BlockFill.changes(in: invalid, edit: request), "\(name), age \(age), version \(version)")
                    var exact = request
                    exact = try exact.updatingConnections(false)
                    XCTAssertEqual(try BlockFill.changes(in: invalid, edit: exact).reduce(0) { $0 + $1.changedCells.count }, 1)
                }
            }
        }
        let unknown = try column([soil: BlockCatalog.resolve("soul_sand")], version: 3465)
        XCTAssertThrowsError(try BlockFill.changes(in: unknown, edit: paint("nether_wart")))
    }

    func testQuarantinedOrInvalidFarmlandCannotSupportANewCrop() throws {
        let below = point + SIMD3(0, -1, 0)
        for position in [nil, below.vector] {
            var source = try column([below: BlockCatalog.resolve("farmland")])
            source.quarantined = [
                QuarantinedRecord(
                    column: point.column, folder: "region", path: ["block_entities"], index: 0, payload: Data([1]), reason: "Unknown", position: position)
            ]
            XCTAssertThrowsError(try BlockFill.changes(in: source, edit: paint("wheat")))
        }
        let invalid = try column([below: BlockState(name: "minecraft:farmland", properties: ["moisture": "100"])])
        XCTAssertThrowsError(try BlockFill.changes(in: invalid, edit: paint("wheat")))
        XCTAssertThrowsError(try BlockFill.changes(in: column([:]), edit: paint("wheat")))
    }

    func testSoilCreatedInTheSameStrokeIsUsedAcrossASectionBoundary() throws {
        let below = point + SIMD3(0, -1, 0)
        for (soil, plant) in [
            ("farmland[moisture=7]", "wheat"), ("soul_sand", "nether_wart[age=2]"), ("grass_block", "sweet_berry_bush[age=3]"),
            ("dirt", "oak_sapling[stage=1]"), ("dirt", "dandelion"),
            ("farmland", "pumpkin_stem[age=7]"), ("red_sand", "dead_bush"), ("soul_soil", "wither_rose"),
        ] {
            let ground = try BlockCatalog.resolve(soil)
            let crop = try BlockCatalog.resolve(plant)
            var pattern = BlockPattern(entries: [.init(state: ground, weight: 1)], seed: 0)
            pattern.overrides = [below: .init(state: ground, weight: 1), point: .init(state: crop, weight: 1)]
            var edit = RegionEdit(selection: BlockSelection(below, point), state: ground, pattern: pattern, cells: [below, point])
            edit = try edit.updatingConnections(true)
            let source = try column([below: BlockCatalog.resolve("stone")])
            let changes = try BlockFill.changes(in: source, edit: edit)
            XCTAssertEqual(changes.reduce(0) { $0 + $1.changedCells.count }, 2)
            XCTAssertEqual(changes.first { $0.page.y == point.section }?.page.state(15, 0, 15), crop)
        }
    }

    func testFilteredCellsAndNoOpsDoNotCreateAFalseSoilFailure() throws {
        let wheat = try BlockCatalog.resolve("wheat")
        let source = try column([point: wheat, point + SIMD3(0, -1, 0): BlockCatalog.resolve("stone")])
        XCTAssertTrue(try BlockFill.changes(in: source, edit: paint("wheat")).isEmpty)
        var edit = try paint("carrots")
        edit = try edit.filtered(matching: try BlockCatalog.resolve("air"), predicate: edit.predicate)
        XCTAssertTrue(try BlockFill.changes(in: source, edit: edit).isEmpty)
    }

    func testWholeSectionShortcutCannotPlaceCropsOnOtherCrops() throws {
        for (name, soil) in [
            ("wheat", "farmland"), ("sweet_berry_bush", "farmland"), ("oak_sapling", "farmland"), ("dandelion", "farmland"),
            ("pumpkin_stem", "farmland"), ("dead_bush", "sand"), ("wither_rose", "farmland"),
        ] {
            let farmland = try BlockCatalog.resolve(soil)
            let source = ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [farmland], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
            var edit = RegionEdit(
                selection: BlockSelection(.init(x: 0, y: 16, z: 0), .init(x: 15, y: 31, z: 15)), state: try BlockCatalog.resolve(name))
            edit = try edit.updatingConnections(true)
            XCTAssertThrowsError(try BlockFill.changes(in: source, edit: edit))
            edit = try edit.selecting(
                BlockSelection(.init(x: 0, y: 16, z: 0), .init(x: 15, y: 16, z: 15)), shape: edit.shape, cells: edit.cells, thickness: edit.thickness)
            XCTAssertEqual(try BlockFill.changes(in: source, edit: edit).reduce(0) { $0 + $1.changedCells.count }, 256)
            let unknown = try column([point + SIMD3(0, -1, 0): farmland], version: 3465)
            XCTAssertThrowsError(try BlockFill.changes(in: unknown, edit: paint(name)))
        }
    }

    func testGroundPlantSoilQuarantineAndInvalidPropertiesRefuseWithoutGuessing() throws {
        let below = point + SIMD3(0, -1, 0)
        for plant in ["sweet_berry_bush", "oak_sapling", "dandelion", "sunflower", "dead_bush", "wither_rose"] {
            for position in [nil, below.vector] {
                var source = try column([below: BlockCatalog.resolve("grass_block")])
                source.quarantined = [
                    QuarantinedRecord(
                        column: point.column, folder: "region", path: ["block_entities"], index: 0, payload: Data([1]), reason: "Unknown", position: position)
                ]
                XCTAssertThrowsError(try BlockFill.changes(in: source, edit: paint(plant)))
            }
            let invalid = try column([below: BlockState(name: "minecraft:grass_block", properties: ["snowy": "unknown"])])
            XCTAssertThrowsError(try BlockFill.changes(in: invalid, edit: paint(plant)))
        }
    }

    private func paint(_ identifier: String) throws -> RegionEdit {
        var edit = RegionEdit(selection: BlockSelection(point, point), state: try BlockCatalog.resolve(identifier), cells: [point])
        edit = try edit.updatingConnections(true)
        return try SurfacePlacement.addingPairs(to: edit)
    }

    private func column(_ states: [BlockPosition: BlockState], version: Int = 3955) throws -> ChunkColumn {
        var sections: [Int: SectionPage] = [:]
        for (y, points) in Dictionary(grouping: states.keys, by: \.section) {
            var palette = [BlockState.air]
            var indices = [UInt16](repeating: 0, count: 4096)
            for point in points {
                palette.append(try XCTUnwrap(states[point]))
                indices[point.index] = UInt16(palette.count - 1)
            }
            sections[y] = SectionPage(y: y, palette: palette, indices: indices)
        }
        return ChunkColumn(address: point.column, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0)
    }
}
