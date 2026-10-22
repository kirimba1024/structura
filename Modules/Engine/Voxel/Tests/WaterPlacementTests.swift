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
        let water = try BlockCatalog.resolve("water[level=7]")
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
        for identifier in ["oak_fence[waterlogged=true]", "oak_slab[waterlogged=true]", "oak_stairs[waterlogged=true]", "seagrass", "tall_seagrass[half=lower]", "tall_seagrass[half=upper]", "kelp[age=7]", "kelp_plant"] {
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
        let malformed = BlockState(name: "minecraft:water", properties: ["level": "unknown"])
        XCTAssertThrowsError(try BlockFill.changes(in: column(malformed), edit: edit(try SurfacePlacement.choice("oak_stairs"))))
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
            let paste = RegionEdit(selection: BlockSelection(point, point), state: .air, clipboard: clipboard, includeAir: includeAir)
            let changes = try BlockFill.changes(in: column(water), edit: paste)
            if includeAir { XCTAssertEqual(changes.first?.page.state(15, 15, 15), .air) } else { XCTAssertTrue(changes.isEmpty) }
        }
    }
}
