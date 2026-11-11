import Formats
import Voxel
import WorldModel
import XCTest

final class WaterPlacementTests: XCTestCase {
    private let point = BlockPosition(x: -1, y: -1, z: -1)

    private func column(_ state: BlockState, version: Int = 3955, quarantined: [QuarantinedRecord]? = nil) -> ChunkColumn {
        ChunkColumn(
            address: point.column, dataVersion: version,
            sections: [-1: SectionPage(y: -1, palette: [state], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, quarantined: quarantined)
    }

    private func edit(_ choice: BlockPattern.Entry) -> RegionEdit {
        RegionEdit(selection: BlockSelection(point, point), state: choice.state, pattern: BlockPattern(entries: [choice], seed: 0), cells: [point])
    }

    func testPaintRetainsDestinationWaterAndExplicitPropertiesAlwaysWin() throws {
        let water = try BlockCatalog.resolve("water[level=0]")
        let wet = try BlockCatalog.resolve("oak_fence[waterlogged=true]")
        for identifier in ["oak_stairs[facing=east,half=top]", "oak_slab[type=top]", "oak_leaves[distance=2]"] {
            let choice = try SurfacePlacement.choice(identifier)
            XCTAssertTrue(choice.retainsWater)
            for source in [water, wet] {
                let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(choice)).first)
                var properties = choice.state.properties
                properties["waterlogged"] = "true"
                XCTAssertEqual(change.page.state(15, 15, 15), BlockState(name: choice.state.name, properties: properties))
            }
            for source in [BlockState.air, try BlockCatalog.resolve("lava"), try BlockCatalog.resolve("oak_fence")] {
                let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(choice)).first)
                XCTAssertEqual(change.page.state(15, 15, 15), choice.state)
            }
        }
        for identifier in ["oak_stairs[waterlogged=false]", "oak_stairs[waterlogged=true]", "oak_slab[type=double]", "waxed_cut_copper_slab[type=double]"] {
            let choice = try SurfacePlacement.choice(identifier)
            XCTAssertFalse(choice.retainsWater)
            XCTAssertEqual(try SurfacePlacement.waterState(choice, replacing: water, dataVersion: 3955), choice.state)
        }
    }

    func testOnlySourceWaterAutomaticallyFillsNewWaterloggedBlocks() throws {
        for level in 0...15 {
            let water = try BlockCatalog.resolve("water[level=\(level)]")
            for identifier in ["oak_stairs[facing=east,half=top]", "oak_slab[type=top]", "oak_leaves[distance=2]", "sea_pickle"] {
                let choice = try SurfacePlacement.choice(identifier)
                XCTAssertTrue(choice.retainsWater)
                let change = try XCTUnwrap(BlockFill.changes(in: column(water), edit: edit(choice)).first)
                var expected = choice.state.properties
                expected["waterlogged"] = level == 0 ? "true" : "false"
                XCTAssertEqual(
                    change.page.state(15, 15, 15), BlockState(name: choice.state.name, properties: expected),
                    "\(identifier) over water level \(level)")
            }
            for explicit in ["false", "true"] {
                let choice = try SurfacePlacement.choice("oak_stairs[waterlogged=\(explicit)]")
                XCTAssertFalse(choice.retainsWater)
                let change = try XCTUnwrap(BlockFill.changes(in: column(water), edit: edit(choice)).first)
                XCTAssertEqual(change.page.state(15, 15, 15), choice.state, "Explicit \(explicit) over water level \(level)")
            }
        }
    }

    func testContainedWaterAndBubbleColumnsStillFillWaterloggedBlocks() throws {
        let choice = try SurfacePlacement.choice("oak_stairs")
        var expected = choice.state.properties
        expected["waterlogged"] = "true"
        let sources = [
            "bubble_column[drag=false]", "bubble_column[drag=true]", "seagrass", "tall_seagrass[half=lower]",
            "tall_seagrass[half=upper]", "kelp[age=7]", "kelp_plant", "oak_fence[waterlogged=true]",
        ]
        for identifier in sources {
            let source = try BlockCatalog.resolve(identifier)
            let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(choice)).first)
            XCTAssertEqual(change.page.state(15, 15, 15), BlockState(name: choice.state.name, properties: expected), identifier)
        }
    }

    func testImplicitWaterLevelUsesTheVerifiedSourceDefault() throws {
        let water = BlockState(name: "minecraft:water", properties: [:])
        let choice = try SurfacePlacement.choice("oak_stairs")
        var expected = choice.state.properties
        expected["waterlogged"] = "true"
        for version in [3700, 3837, 3955] {
            let change = try XCTUnwrap(BlockFill.changes(in: column(water, version: version), edit: edit(choice)).first)
            XCTAssertEqual(change.page.state(15, 15, 15), BlockState(name: choice.state.name, properties: expected))
        }
    }

    func testDrySourcesClearImplicitWetDefaultsButKeepExplicitWaterlogged() throws {
        let automatic = try SurfacePlacement.choice("sea_pickle")
        XCTAssertTrue(automatic.retainsWater)
        XCTAssertEqual(automatic.state.properties["waterlogged"], "true")
        var expected = automatic.state.properties
        expected["waterlogged"] = "false"
        for source in [BlockState.air, try BlockCatalog.resolve("stone"), try BlockCatalog.resolve("lava")] {
            let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(automatic)).first)
            XCTAssertEqual(change.page.state(15, 15, 15), BlockState(name: automatic.state.name, properties: expected))
            for explicit in ["false", "true"] {
                let choice = try SurfacePlacement.choice("sea_pickle[waterlogged=\(explicit)]")
                XCTAssertFalse(choice.retainsWater)
                let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(choice)).first)
                XCTAssertEqual(change.page.state(15, 15, 15), choice.state)
            }
        }
        let unknown = BlockState(name: "test:unknown", properties: [:])
        XCTAssertThrowsError(try SurfacePlacement.waterState(automatic, replacing: unknown, dataVersion: 3955))
        XCTAssertThrowsError(try SurfacePlacement.waterState(automatic, replacing: .air, dataVersion: 3465))
    }

    func testIdenticalMixtureStatesKeepDistinctExplicitWaterChoices() throws {
        let mixture = try XCTUnwrap(BlockExpression.pattern("oak_stairs; oak_stairs[waterlogged=false]", seed: 7, gradient: .x, manual: true))
        XCTAssertEqual(mixture.entries[0].state, mixture.entries[1].state)
        XCTAssertEqual(mixture.entries.map(\.retainsWater), [true, false])
        let selection = BlockSelection(BlockPosition(x: -16, y: -1, z: -1), point)
        let edit = RegionEdit(selection: selection, state: mixture.entries[0].state, pattern: mixture)
        let change = try XCTUnwrap(BlockFill.changes(in: column(try BlockCatalog.resolve("water")), edit: edit).first)
        for x in 0..<16 { XCTAssertEqual(change.page.state(x, 15, 15).properties["waterlogged"], x < 8 ? "true" : "false") }
        let exact = try XCTUnwrap(BlockExpression.pattern("oak_stairs", seed: 0, gradient: nil))
        XCTAssertFalse(exact.entries[0].retainsWater)
    }

    func testEraseRestoresOnlyWaterContainedInTheRemovedBlock() throws {
        let choice = BlockPattern.Entry(state: .air, weight: 1, retainsWater: true)
        for identifier in [
            "oak_fence[waterlogged=true]", "oak_slab[waterlogged=true]", "oak_stairs[waterlogged=true]", "seagrass", "tall_seagrass[half=lower]",
            "tall_seagrass[half=upper]", "kelp[age=7]", "kelp_plant",
        ] {
            let source = try BlockCatalog.resolve(identifier)
            let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(choice)).first)
            XCTAssertEqual(change.page.state(15, 15, 15), try BlockCatalog.resolve("water"))
        }
        for identifier in ["oak_fence", "water[level=7]", "bubble_column", "lava", "stone"] {
            let source = try BlockCatalog.resolve(identifier)
            let change = try XCTUnwrap(BlockFill.changes(in: column(source), edit: edit(choice)).first)
            XCTAssertEqual(change.page.state(15, 15, 15), .air)
        }
        let exact = BlockPattern.Entry(state: .air, weight: 1)
        XCTAssertEqual(try SurfacePlacement.waterState(exact, replacing: try BlockCatalog.resolve("oak_fence[waterlogged=true]"), dataVersion: 3955), .air)
    }

    func testQuarantineUnknownVersionsAndMalformedFluidStatesCannotBecomeEmpty() throws {
        let choice = BlockPattern.Entry(state: .air, weight: 1, retainsWater: true)
        let source = try BlockCatalog.resolve("oak_fence[waterlogged=true]")
        for position in [nil, point.vector] {
            let record = QuarantinedRecord(
                column: point.column, folder: "region", path: ["block_entities"], index: 0,
                payload: Data([1]), reason: "Unknown", position: position)
            XCTAssertThrowsError(try BlockFill.changes(in: column(source, quarantined: [record]), edit: edit(choice)))
        }
        XCTAssertThrowsError(try BlockFill.changes(in: column(source, version: 3465), edit: edit(choice)))
        let foreign = BlockState(name: "test:waterlogged", properties: ["waterlogged": "true"])
        XCTAssertThrowsError(try BlockFill.changes(in: column(foreign), edit: edit(choice)))
        let fill = try SurfacePlacement.choice("oak_stairs")
        XCTAssertThrowsError(try BlockFill.changes(in: column(foreign), edit: edit(fill)))
        for properties in [["level": "unknown"], ["level": "-1"], ["level": "16"]] {
            let malformed = BlockState(name: "minecraft:water", properties: properties)
            XCTAssertThrowsError(try BlockFill.changes(in: column(malformed), edit: edit(fill)))
        }
        let flowing = try BlockCatalog.resolve("water[level=1]")
        XCTAssertThrowsError(try BlockFill.changes(in: column(flowing, version: 3465), edit: edit(fill)))
        let unknown = BlockPattern.Entry(state: BlockState(name: "test:stairs", properties: ["waterlogged": "false"]), weight: 1, retainsWater: true)
        XCTAssertThrowsError(try SurfacePlacement.waterState(unknown, replacing: flowing, dataVersion: 3955))
    }

    func testPairExpansionKeepsWaterMetadataAndPasteKeepsItsExactAirPolicy() throws {
        let first = BlockPosition(x: 0, y: 1, z: 0)
        let last = BlockPosition(x: 3, y: 1, z: 0)
        let pattern = try XCTUnwrap(BlockExpression.pattern("oak_stairs; red_bed[facing=east]", seed: 0, gradient: .x, manual: true))
        let expanded = try SurfacePlacement.addingPairs(
            to: RegionEdit(
                selection: BlockSelection(first, last),
                state: pattern.entries[0].state, pattern: pattern, cells: [first, last]))
        XCTAssertEqual(expanded.pattern?.entry(at: first, in: expanded.selection).retainsWater, true)
        XCTAssertEqual(expanded.pattern?.entry(at: last, in: expanded.selection).retainsWater, false)
        let water = try BlockCatalog.resolve("water")
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        for includeAir in [true, false] {
            let paste = RegionEdit(selection: BlockSelection(point, point), pasting: clipboard, includeAir: includeAir)
            let changes = try BlockFill.changes(in: column(water), edit: paste)
            if includeAir { XCTAssertEqual(changes.first?.page.state(15, 15, 15), .air) } else { XCTAssertTrue(changes.isEmpty) }
        }
    }
}
