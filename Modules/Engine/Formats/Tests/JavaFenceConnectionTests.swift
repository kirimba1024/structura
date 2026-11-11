import Formats
import WorldModel
import XCTest

final class JavaFenceConnectionTests: XCTestCase {
    func testNativeFenceGroupsAndNonCubeSupportsUseTheVerifiedProfiles() throws {
        let oak = try BlockCatalog.resolve("oak_fence")
        let nether = try BlockCatalog.resolve("nether_brick_fence")
        for version in [3700, 3837, 3955] {
            for side in BlockDirection.horizontal {
                for identifier in ["stone", "glass", "oak_slab[type=double]"] {
                    XCTAssertTrue(try JavaHorizontalConnections.connects(oak, to: BlockCatalog.resolve(identifier), direction: side, dataVersion: version))
                }
                for identifier in ["oak_leaves", "water", "oak_slab[type=bottom]", "oak_slab[type=top]"] {
                    XCTAssertFalse(try JavaHorizontalConnections.connects(oak, to: BlockCatalog.resolve(identifier), direction: side, dataVersion: version))
                }
                for identifier in ["spruce_fence", "crimson_fence", "bamboo_fence"] {
                    let wood = try BlockCatalog.resolve(identifier)
                    XCTAssertTrue(try JavaHorizontalConnections.connects(oak, to: wood, direction: side, dataVersion: version))
                    XCTAssertFalse(try JavaHorizontalConnections.connects(nether, to: wood, direction: side, dataVersion: version))
                }
                XCTAssertFalse(try JavaHorizontalConnections.connects(oak, to: nether, direction: side, dataVersion: version))
                XCTAssertTrue(try JavaHorizontalConnections.connects(nether, to: nether, direction: side, dataVersion: version))
            }
        }
    }

    func testGateAndStairOrientationFollowTheNativeNeighbourFace() throws {
        let oak = try BlockCatalog.resolve("oak_fence")
        for version in [3700, 3837, 3955] {
            for open in ["false", "true"] {
                let north = try BlockCatalog.resolve("oak_fence_gate[facing=north,open=" + open + "]")
                let east = try BlockCatalog.resolve("oak_fence_gate[facing=east,open=" + open + "]")
                XCTAssertTrue(try JavaHorizontalConnections.connects(oak, to: north, direction: .east, dataVersion: version))
                XCTAssertFalse(try JavaHorizontalConnections.connects(oak, to: north, direction: .north, dataVersion: version))
                XCTAssertTrue(try JavaHorizontalConnections.connects(oak, to: east, direction: .north, dataVersion: version))
                XCTAssertFalse(try JavaHorizontalConnections.connects(oak, to: east, direction: .east, dataVersion: version))
            }
            let stairs = try BlockCatalog.resolve("oak_stairs[facing=north,half=bottom,shape=straight]")
            XCTAssertTrue(try JavaHorizontalConnections.connects(oak, to: stairs, direction: .south, dataVersion: version))
            XCTAssertFalse(try JavaHorizontalConnections.connects(oak, to: stairs, direction: .north, dataVersion: version))
        }
    }

    func testUnknownPropertiesVersionsAndDynamicModelsAreVisibleRefusals() throws {
        let fence = try BlockCatalog.resolve("oak_fence")
        for neighbour in [
            BlockState(name: "test:stone", properties: [:]),
            BlockState(name: "minecraft:stone", properties: ["unknown": "true"]),
            try BlockCatalog.resolve("moving_piston"),
        ] {
            XCTAssertThrowsError(try JavaHorizontalConnections.connects(fence, to: neighbour, direction: .east, dataVersion: 3955))
        }
        XCTAssertThrowsError(try JavaHorizontalConnections.connects(fence, to: BlockCatalog.resolve("stone"), direction: .up, dataVersion: 3955))
        XCTAssertThrowsError(try JavaHorizontalConnections.connects(fence, to: BlockCatalog.resolve("stone"), direction: .east, dataVersion: 9999))
        XCTAssertThrowsError(
            try JavaHorizontalConnections.connects(
                BlockState(name: "minecraft:oak_fence", properties: ["east": "unknown"]),
                to: BlockCatalog.resolve("stone"), direction: .east, dataVersion: 3955))
        XCTAssertFalse(try JavaHorizontalConnections.isConnectable(BlockState(name: "test:oak_fence", properties: [:])))
    }

    func testEveryNativeShulkerBoxIsANonConnectingNeighbourInEveryOrientation() throws {
        let names = try BlockCatalog.shared.get().blocks.keys.filter { $0 == "minecraft:shulker_box" || $0.hasSuffix("_shulker_box") }.sorted()
        XCTAssertEqual(names.count, 17)
        for version in [3700, 3837, 3955] {
            for name in names {
                for facing in BlockDirection.allCases {
                    let box = try BlockCatalog.resolve(name + "[facing=" + facing.rawValue + "]")
                    for id in ["oak_fence", "nether_brick_fence", "glass_pane", "iron_bars", "cobblestone_wall"] {
                        let block = try BlockCatalog.resolve(id)
                        for side in BlockDirection.horizontal {
                            XCTAssertFalse(
                                try JavaHorizontalConnections.connects(block, to: box, direction: side, dataVersion: version),
                                "\(version): \(id) → \(box.identifier)")
                        }
                    }
                }
            }
        }
    }
}
