import Formats
import Foundation
import WorldModel
import XCTest

final class JavaCircuitConnectionTests: XCTestCase {
    private struct WireCase: Decodable {
        let neighbour: String
        let side: Int
        let layout: Int
        let dot: Int
        let expected: String
        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            neighbour = try values.decode(String.self)
            side = try values.decode(Int.self)
            layout = try values.decode(Int.self)
            dot = try values.decode(Int.self)
            expected = try values.decode(String.self)
        }
    }
    private struct RailCases: Decodable {
        let targets: [String]
        let results: String
    }
    private struct Native: Decodable {
        let wire: [WireCase]
        let rail: RailCases
        let signal: [SignalCase]
    }
    private struct SignalCase: Decodable {
        let source: String
        let side: Int
        let through: Int
        let expected: Bool
        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            source = try values.decode(String.self)
            side = try values.decode(Int.self)
            through = try values.decode(Int.self)
            expected = try values.decode(Bool.self)
        }
    }
    private func native() throws -> [String: Native] {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "NativeCircuitShapes.json", withExtension: "gz", subdirectory: "Fixtures"))
        return try JSONDecoder().decode([String: Native].self, from: Inflater.decode(Data(contentsOf: file)))
    }
    func testWireStepsComponentsAndDotCrossMatchAllThreeClients() throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let sides: [BlockDirection] = [.north, .east, .south, .west]
        let dot = try BlockCatalog.resolve("redstone_wire[power=7]")
        let cross = try BlockCatalog.resolve("redstone_wire[power=7,north=side,east=side,south=side,west=side]")
        let stone = try BlockCatalog.resolve("stone")
        var count = 0
        for (version, cases) in try native() {
            for sample in cases.wire {
                let next = point + sides[sample.side].vector
                let state = sample.dot == 0 ? dot : cross
                var world: [BlockPosition: BlockState] = [point: state, next: try BlockState(identifier: sample.neighbour)]
                if sample.layout & 1 != 0 { world[next + BlockDirection.up.vector] = dot }
                if sample.layout & 2 != 0 { world[next + BlockDirection.down.vector] = dot }
                if sample.layout & 4 != 0 { world[point + BlockDirection.up.vector] = stone }
                let result = try JavaCircuitConnections.wire(state, at: point, dataVersion: Int(version)!) { world[$0] ?? .air }
                let expected = try BlockState(identifier: "minecraft:redstone_wire[" + sample.expected + "]")
                guard result == expected else {
                    return XCTFail(
                        "Native \(version), wire \(sample.neighbour), side \(sample.side), layout \(sample.layout), dot \(sample.dot): \(result), expected \(expected)"
                    )
                }
                count += 1
            }
        }
        XCTAssertEqual(count, 63_744)
    }
    func testRailEndpointsCurvesRisesAndJunctionsMatchAllThreeClients() throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let sides: [BlockDirection] = [.north, .east, .south, .west]
        let shapes = [
            "north_south", "east_west", "ascending_east", "ascending_west", "ascending_north", "ascending_south", "south_east", "south_west", "north_west",
            "north_east",
        ]
        let choices = try [
            "air", "rail[shape=north_south]", "rail[shape=east_west]", "rail[shape=north_east]", "rail[shape=south_west]", "rail[shape=north_south]",
            "rail[shape=east_west]",
        ].map(BlockCatalog.resolve)
        let heights = [0, 0, 0, 0, 0, 1, -1]
        var count = 0
        for (version, native) in try native() {
            let expected = Array(native.rail.results.utf8)
            var index = 0
            for identifier in native.rail.targets {
                let target = try BlockState(identifier: identifier)
                for powered in [false, true] {
                    for code in 0..<2401 {
                        var world: [BlockPosition: BlockState] = [point: target]
                        var points = [point]
                        var remaining = code
                        for side in sides {
                            let option = remaining % 7
                            remaining /= 7
                            let next = point + side.vector + SIMD3(0, heights[option], 0)
                            points.append(next)
                            if option != 0 { world[next] = choices[option] }
                        }
                        let changes = try JavaRailConnections.updates(target, at: point, dataVersion: Int(version)!, powered: { powered }) { world[$0] ?? .air }
                        for position in points {
                            let result = changes[position] ?? world[position] ?? .air
                            let encoded = result.isAir ? UInt8(45) : UInt8(97 + (shapes.firstIndex(of: result.properties["shape"]!)!))
                            guard encoded == expected[index] else {
                                return XCTFail(
                                    "Native \(version), rail \(identifier), powered \(powered), neighbours \(code), at \(position): \(result), expected \(expected[index] == 45 ? "air" : shapes[Int(expected[index] - 97)])"
                                )
                            }
                            index += 1
                        }
                        count += 1
                    }
                }
            }
            XCTAssertEqual(index, expected.count)
        }
        XCTAssertEqual(count, 403_368)
    }
    func testWirePreservesPowerAndExplicitDotAndRefusesUnknownContext() throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let wire = try BlockCatalog.resolve("redstone_wire[power=12]")
        let explicit = try JavaCircuitConnections.wire(wire, at: point, preserving: Set(BlockDirection.horizontal.map(\.rawValue)), dataVersion: 3955) { _ in
            throw WorldError.invalid("Explicit directions must not read neighbours")
        }
        XCTAssertEqual(explicit, wire)
        for unknown in [BlockState.omitted, BlockState(name: "test:block", properties: [:]), try BlockCatalog.resolve("moving_piston")] {
            XCTAssertThrowsError(
                try JavaCircuitConnections.wire(wire, at: point, dataVersion: 3955) { $0 == point + BlockDirection.east.vector ? unknown : .air })
        }
        XCTAssertThrowsError(try JavaCircuitConnections.wire(wire, at: point, dataVersion: 9999) { _ in .air })
    }
    func testSavedJunctionSignalsMatchTheNativeLevelIncludingConduction() throws {
        let point = BlockPosition.zero
        let sides: [BlockDirection] = [.north, .east, .south, .west, .up, .down]
        let stone = try BlockCatalog.resolve("stone")
        var count = 0
        for (version, cases) in try native() {
            for sample in cases.signal {
                let side = sides[sample.side].vector
                let source = point + side &* (sample.through + 1)
                var world: [BlockPosition: BlockState] = [source: try BlockState(identifier: sample.source)]
                if sample.through == 1 { world[point + side] = stone }
                let result = try JavaCircuitConnections.hasSignal(at: point, dataVersion: Int(version)!) { world[$0] ?? .air }
                guard result == sample.expected else {
                    return XCTFail(
                        "Native \(version), signal \(sample.source), side \(sample.side), conductor \(sample.through): \(result), expected \(sample.expected)")
                }
                count += 1
            }
        }
        XCTAssertEqual(count, 10_476)
        let west = point + BlockDirection.west.vector
        let world: [BlockPosition: BlockState] = [
            west: stone, west + BlockDirection.north.vector: .omitted,
            west + BlockDirection.west.vector: try BlockCatalog.resolve("lever[face=wall,facing=west,powered=true]"),
        ]
        XCTAssertTrue(try JavaCircuitConnections.hasSignal(at: point, dataVersion: 3955) { world[$0] ?? .air })
        XCTAssertThrowsError(try JavaCircuitConnections.hasSignal(at: point, dataVersion: 3955) { _ in throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
    func testRailKeepsPoweredWaterAndRejectsUnknownEndpoint() throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let target = try BlockCatalog.resolve("powered_rail[powered=true,waterlogged=true]")
        let changes = try JavaRailConnections.updates(
            target, at: point, dataVersion: 3955,
            powered: {
                XCTFail("Straight rails do not need junction power")
                return false
            }
        ) {
            $0 == point + BlockDirection.east.vector ? try BlockCatalog.resolve("rail") : .air
        }
        XCTAssertEqual(changes[point]?.properties["shape"], "east_west")
        XCTAssertEqual(changes[point]?.properties["powered"], "true")
        XCTAssertEqual(changes[point]?.properties["waterlogged"], "true")
        XCTAssertThrowsError(try JavaRailConnections.updates(target, at: point, dataVersion: 3955, powered: { false }) { _ in .omitted })
    }

    func testNeighbourUpdatesRequireAnOrdinaryThreeWayJunctionIncludingRaisedRails() throws {
        let point = BlockPosition(x: -1, y: -1, z: 15)
        let sides: [BlockDirection] = [.north, .south, .east, .west]
        let target = try BlockCatalog.resolve("rail[waterlogged=true]")
        let rail = try BlockCatalog.resolve("rail")
        for version in [3700, 3837, 3955] {
            for height in [-1, 0, 1] {
                for count in 0...4 {
                    var world: [BlockPosition: BlockState] = [point: target]
                    for side in sides.prefix(count) { world[point + side.vector + SIMD3(0, height, 0)] = rail }
                    let changes = try JavaRailConnections.updates(
                        target, at: point, dataVersion: version, placing: false,
                        powered: {
                            XCTAssertEqual(count, 3, "Only a three-way junction needs its saved signal")
                            return false
                        }
                    ) { world[$0] ?? .air }
                    if count == 3 {
                        XCTAssertEqual(changes[point]?.properties["shape"], "south_east")
                        XCTAssertEqual(changes[point]?.properties["waterlogged"], "true")
                    } else {
                        XCTAssertTrue(changes.isEmpty)
                    }
                }
            }
        }
        for name in ["powered_rail", "detector_rail", "activator_rail"] {
            let target = try BlockCatalog.resolve(name + "[powered=true]")
            let changes = try JavaRailConnections.updates(
                target, at: point, dataVersion: 3955, placing: false,
                powered: {
                    XCTFail("A signal update does not choose the shape of this rail")
                    return false
                }
            ) { _ in
                XCTFail("This rail has no neighbour shape update")
                return .air
            }
            XCTAssertTrue(changes.isEmpty)
        }
    }

    func testAnUnchangedJunctionDoesNotReconnectEndpointsButPlacementDoes() throws {
        let point = BlockPosition.zero
        let east = point + BlockDirection.east.vector
        let target = try BlockCatalog.resolve("rail[shape=north_east]")
        let rail = try BlockCatalog.resolve("rail")
        let world = [point: target, point + BlockDirection.north.vector: rail, point + BlockDirection.south.vector: rail, east: rail]
        for version in [3700, 3837, 3955] {
            let unchanged = try JavaRailConnections.updates(target, at: point, dataVersion: version, placing: false, powered: { true }) { world[$0] ?? .air }
            XCTAssertTrue(unchanged.isEmpty)
            let placed = try JavaRailConnections.updates(target, at: point, dataVersion: version, powered: { true }) { world[$0] ?? .air }
            XCTAssertEqual(placed[point], target)
            XCTAssertEqual(placed[east]?.properties["shape"], "east_west")
        }
    }
}
