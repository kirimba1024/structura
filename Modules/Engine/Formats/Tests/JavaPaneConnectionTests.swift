import Formats
import WorldModel
import XCTest

final class JavaPaneConnectionTests: XCTestCase {
    func testAllNativePaneKindsConnectToEachOtherAndSolidFaces() throws {
        let catalog = try BlockCatalog.shared.get()
        let panes = catalog.blocks.keys.filter { $0 == "minecraft:iron_bars" || $0 == "minecraft:glass_pane" || $0.hasSuffix("_stained_glass_pane") }.sorted()
        XCTAssertEqual(panes.count, 18)
        for version in [3700, 3837, 3955] {
            for identifier in panes {
                let pane = try BlockCatalog.resolve(identifier)
                XCTAssertTrue(try JavaHorizontalConnections.isConnectable(pane))
                for side in BlockDirection.horizontal {
                    for support in panes + ["stone", "glass", "tinted_glass", "oak_slab[type=double]", "cobblestone_wall"] {
                        XCTAssertTrue(
                            try JavaHorizontalConnections.connects(pane, to: BlockCatalog.resolve(support), direction: side, dataVersion: version),
                            identifier + " → " + support)
                    }
                    for support in [
                        "air", "water", "oak_leaves", "oak_fence", "nether_brick_fence", "oak_fence_gate", "oak_slab[type=bottom]",
                        "oak_slab[type=top]",
                    ] {
                        XCTAssertFalse(
                            try JavaHorizontalConnections.connects(pane, to: BlockCatalog.resolve(support), direction: side, dataVersion: version),
                            identifier + " → " + support)
                    }
                }
            }
        }
    }

    func testNativePaneConnectionsUseTheFacingStairSupportAndPreserveFenceSeparation() throws {
        let pane = try BlockCatalog.resolve("glass_pane")
        let fence = try BlockCatalog.resolve("oak_fence")
        for version in [3700, 3837, 3955] {
            for facing in BlockDirection.horizontal {
                let stairs = try BlockCatalog.resolve("oak_stairs[facing=" + facing.rawValue + ",half=bottom,shape=straight]")
                for side in BlockDirection.horizontal {
                    XCTAssertEqual(try JavaHorizontalConnections.connects(pane, to: stairs, direction: side, dataVersion: version), side == facing.opposite)
                    XCTAssertFalse(try JavaHorizontalConnections.connects(fence, to: pane, direction: side, dataVersion: version))
                }
            }
        }
    }

    func testUnknownNeighboursAndBlockDataDependentSupportRefuseWithoutGuessing() throws {
        let pane = try BlockCatalog.resolve("glass_pane")
        for version in [3700, 3837, 3955] {
            for neighbour in [
                BlockState(name: "test:glass_pane", properties: [:]), BlockState.omitted,
                BlockState(name: "minecraft:stone", properties: ["unknown": "true"]),
                try BlockCatalog.resolve("shulker_box"), try BlockCatalog.resolve("moving_piston"),
            ] {
                XCTAssertThrowsError(try JavaHorizontalConnections.connects(pane, to: neighbour, direction: .east, dataVersion: version))
            }
        }
        XCTAssertThrowsError(try JavaHorizontalConnections.connects(pane, to: .air, direction: .up, dataVersion: 3955))
        XCTAssertThrowsError(try JavaHorizontalConnections.connects(pane, to: .air, direction: .east, dataVersion: 9999))
        XCTAssertThrowsError(
            try JavaHorizontalConnections.connects(BlockState(name: pane.name, properties: ["east": "unknown"]), to: .air, direction: .east, dataVersion: 3955))
        XCTAssertFalse(try JavaHorizontalConnections.isConnectable(BlockState(name: "test:glass_pane", properties: [:])))
        XCTAssertFalse(try JavaHorizontalConnections.isConnectable(BlockState(name: "minecraft:new_pane", properties: [:])))
    }
}
