import Formats
import Foundation
import WorldModel
import XCTest

final class JavaWallConnectionTests: XCTestCase {
    private struct NativeCase: Decodable {
        let above: String
        let dynamic: Bool
        let results: [String]
    }

    func testAllNativeWallShapesMatchInstalledClientsForEveryConnectionCombination() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "NativeWallStates.json", withExtension: "gz", subdirectory: "Fixtures"))
        let cases = try JSONDecoder().decode([String: [NativeCase]].self, from: Inflater.decode(Data(contentsOf: file)))
        let wall = try BlockCatalog.resolve("cobblestone_wall")
        var checked = 0
        for (version, entries) in cases {
            XCTAssertEqual(entries.count, 559)
            for entry in entries {
                let above = try BlockState(identifier: entry.above)
                for (mask, expected) in entry.results.enumerated() {
                    let connections = Set(BlockDirection.horizontal.filter { mask & (1 << $0.quarterTurnsFromNorth!) != 0 })
                    if entry.dynamic {
                        XCTAssertThrowsError(try JavaHorizontalConnections.wallState(wall, above: above, connections: connections, dataVersion: Int(version)!))
                    } else {
                        let actual = try JavaHorizontalConnections.wallState(wall, above: above, connections: connections, dataVersion: Int(version)!)
                        XCTAssertEqual(actual, try BlockState(identifier: "minecraft:cobblestone_wall[" + expected + "]"), entry.above + " / " + String(mask))
                    }
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 26_832)
    }

    func testAllWallKindsConnectToWallsBarsGatesAndNativeSolidFaces() throws {
        let catalog = try BlockCatalog.shared.get()
        for version in [3700, 3837, 3955] {
            let schema = try JavaBlockRegistry.schema(dataVersion: version)
            let walls = catalog.blocks.keys.filter { $0.hasSuffix("_wall") && schema.definitions?[$0] != nil && (version == 3955 || !$0.contains("tuff")) }
                .sorted()
            XCTAssertEqual(walls.count, version == 3955 ? 25 : 22)
            for name in walls {
                let wall = try BlockCatalog.resolve(name)
                XCTAssertTrue(try JavaHorizontalConnections.isConnectable(wall))
                XCTAssertTrue(try JavaHorizontalConnections.isWall(wall))
                for side in BlockDirection.horizontal {
                    for support in ["stone", "cobblestone_wall", "glass_pane", "iron_bars", "oak_slab[type=double]"] {
                        XCTAssertTrue(try JavaHorizontalConnections.connects(wall, to: BlockCatalog.resolve(support), direction: side, dataVersion: version))
                    }
                    for support in ["air", "water", "oak_fence", "oak_leaves", "oak_slab[type=bottom]", "oak_slab[type=top]"] {
                        XCTAssertFalse(try JavaHorizontalConnections.connects(wall, to: BlockCatalog.resolve(support), direction: side, dataVersion: version))
                    }
                    let gate = try BlockCatalog.resolve("oak_fence_gate[facing=north]")
                    XCTAssertEqual(
                        try JavaHorizontalConnections.connects(wall, to: gate, direction: side, dataVersion: version), side == .east || side == .west)
                }
            }
        }
    }

    func testExplicitWallSidesPostAndWaterSurviveWhileUnknownShapesRefuse() throws {
        let wall = try BlockCatalog.resolve("cobblestone_wall[north=low,up=true,waterlogged=true]")
        let actual = try JavaHorizontalConnections.wallState(
            wall, above: BlockCatalog.resolve("stone"), connections: [.north, .south], preserving: ["north", "up"], dataVersion: 3955)
        XCTAssertEqual(actual.properties["north"], "low")
        XCTAssertEqual(actual.properties["south"], "tall")
        XCTAssertEqual(actual.properties["up"], "true")
        XCTAssertEqual(actual.properties["waterlogged"], "true")
        for above in [
            BlockState(name: "test:stone", properties: [:]), try BlockCatalog.resolve("shulker_box"), try BlockCatalog.resolve("bamboo"),
            try BlockCatalog.resolve("pointed_dripstone"), BlockState.omitted,
        ] {
            XCTAssertThrowsError(try JavaHorizontalConnections.wallState(wall, above: above, connections: [.north], dataVersion: 3955))
        }
        XCTAssertThrowsError(try JavaHorizontalConnections.wallState(wall, above: .air, connections: [], dataVersion: 9999))
        XCTAssertFalse(try JavaHorizontalConnections.isConnectable(BlockState(name: "test:cobblestone_wall", properties: [:])))
    }
}
