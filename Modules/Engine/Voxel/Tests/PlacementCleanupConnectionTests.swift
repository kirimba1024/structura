import Formats
import Voxel
import WorldModel
import XCTest

final class PlacementCleanupConnectionTests: XCTestCase {
    func testPreparationUsesNativePaneSupportInsteadOfTreatingEveryBlockAsSolid() throws {
        for version in [3700, 3837, 3955] {
            for (support, expected) in [
                ("water", false), ("oak_fence", false), ("oak_leaves", false),
                ("oak_slab[type=bottom]", false), ("oak_slab[type=double]", true),
                ("oak_stairs[facing=west,half=bottom,shape=straight]", true),
            ] {
                let pane = try BlockCatalog.resolve("glass_pane[east=true]")
                let source = BlockClipboard(
                    dataVersion: version, size: SIMD3(2, 1, 1), palette: [pane, try BlockCatalog.resolve(support)], indices: [0, 1], objects: [])
                let prepared = try PlacementCleanup.prepare(source)
                XCTAssertEqual(prepared.state(.zero)?.properties["east"], expected ? "true" : "false", support)
                XCTAssertEqual(prepared.state(.init(x: 1, y: 0, z: 0)), source.state(.init(x: 1, y: 0, z: 0)))
            }
        }
    }

    func testMissingNeighboursAndModdedPanesKeepTheirExplicitConnections() throws {
        for name in ["minecraft:glass_pane", "example:glass_pane"] {
            let pane = BlockState(name: name, properties: ["east": "true", "west": "true"])
            let source = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [pane], indices: [0, .max], objects: [])
            let prepared = try PlacementCleanup.prepare(source)
            XCTAssertEqual(prepared.state(.zero), pane)
            XCTAssertNil(prepared.state(.init(x: 1, y: 0, z: 0)))
        }
    }

    func testUnverifiedVersionOrNeighbourFailsBeforeProducingAPlacement() throws {
        let pane = try BlockCatalog.resolve("glass_pane")
        for (version, support) in [(9999, BlockState.air), (3955, BlockState(name: "example:support", properties: [:]))] {
            let source = BlockClipboard(dataVersion: version, size: SIMD3(2, 1, 1), palette: [pane, support], indices: [0, 1], objects: [])
            XCTAssertThrowsError(try PlacementCleanup.prepare(source))
        }
    }
}
