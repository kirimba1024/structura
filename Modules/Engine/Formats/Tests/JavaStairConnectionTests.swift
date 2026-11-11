import Formats
import Foundation
import WorldModel
import XCTest

final class JavaStairConnectionTests: XCTestCase {
    private struct Native: Decodable {
        let states: [String]
        let kinds: [String]
        let results: String
    }

    func testEveryNativeNeighbourCombinationMatchesAllThreeClients() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "NativeStairShapes.json", withExtension: "gz", subdirectory: "Fixtures"))
        let profiles = try JSONDecoder().decode([String: Native].self, from: Inflater.decode(Data(contentsOf: file)))
        let directions: [BlockDirection] = [.north, .east, .south, .west]
        let names = ["straight", "inner_left", "inner_right", "outer_left", "outer_right"]
        var checked = 0
        for (version, native) in profiles {
            let dataVersion = try XCTUnwrap(Int(version))
            XCTAssertEqual(try JavaHorizontalConnections.stairKinds(dataVersion: dataVersion), Set(native.kinds))
            let states = try native.states.map { try BlockState(identifier: $0) }
            let neighbours = [BlockState.air] + states
            let results = Array(native.results.utf8)
            XCTAssertEqual(results.count, 52_488)
            for (target, state) in states.enumerated() {
                for code in 0..<6561 {
                    var remaining = code
                    var near: [BlockDirection: BlockState] = [:]
                    for direction in directions {
                        near[direction] = neighbours[remaining % 9]
                        remaining /= 9
                    }
                    let result = try JavaStairConnections.state(state, dataVersion: dataVersion) { near[$0]! }
                    let expected = names[Int(results[target * 6561 + code] - 48)]
                    guard result.properties["shape"] == expected else {
                        return XCTFail(
                            "Native \(version): \(state), neighbours \(code): \(String(describing: result.properties["shape"])) instead of \(expected)")
                    }
                    var properties = state.properties
                    properties["shape"] = expected
                    XCTAssertEqual(result.properties, properties)
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 157_464)
    }

    func testAllKindsMixMaterialsAndPreserveTheOtherProperties() throws {
        for version in [3700, 3837, 3955] {
            let kinds = try JavaHorizontalConnections.stairKinds(dataVersion: version)
            XCTAssertEqual(kinds.count, 56)
            for name in kinds {
                let block = try BlockCatalog.resolve(name + "[facing=north,half=top,waterlogged=true]")
                XCTAssertTrue(try JavaHorizontalConnections.isStair(block))
                let neighbour = try BlockCatalog.resolve("brick_stairs[facing=west,half=top]")
                let result = try JavaStairConnections.state(block, dataVersion: version) { $0 == .north ? neighbour : .air }
                XCTAssertEqual(result.properties["shape"], "outer_left")
                XCTAssertEqual(result.properties["waterlogged"], "true")
                XCTAssertEqual(result.properties["half"], "top")
                XCTAssertEqual(result.name, name)
            }
        }
    }

    func testUnknownRequiredNeighboursRefuseAndOuterCornersDoNotReadTheUnusedBack() throws {
        let stair = try BlockCatalog.resolve("oak_stairs[facing=north]")
        for unknown in [
            BlockState.omitted, BlockState(name: "test:stairs", properties: [:]),
            BlockState(name: "minecraft:oak_stairs", properties: ["half": "unknown"]),
        ] {
            XCTAssertThrowsError(try JavaStairConnections.state(stair, dataVersion: 3955) { _ in unknown })
        }
        let front = try BlockCatalog.resolve("stone_stairs[facing=west]")
        let outer = try JavaStairConnections.state(stair, dataVersion: 3955) {
            if $0 == .north { return front }
            if $0 == .east { return .air }
            throw WorldError.invalid("An unused neighbour was read")
        }
        XCTAssertEqual(outer.properties["shape"], "outer_left")
        XCTAssertThrowsError(try JavaStairConnections.state(stair, dataVersion: 9999) { _ in .air })
        XCTAssertFalse(try JavaHorizontalConnections.isStair(BlockState(name: "test:oak_stairs", properties: [:])))
    }
}
