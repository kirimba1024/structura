import Formats
import Foundation
import WorldModel
import XCTest

final class JavaChestConnectionTests: XCTestCase {
    private struct Native: Decodable {
        let states: [String]
        let targets: [Int]
        let neighbours: [Int]
        let placed: [Int]
        let updates: Data
        let placements: Data
    }

    func testEveryNativePlacementAndNeighbourUpdateMatchesThreeInstalledClients() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "NativeChestShapes.json", withExtension: "gz", subdirectory: "Fixtures"))
        let profiles = try JSONDecoder().decode([String: Native].self, from: Inflater.decode(Data(contentsOf: file)))
        let sides: [BlockDirection] = [.north, .east, .south, .west, .up, .down]
        var count = 0
        for (version, profile) in profiles {
            let version = try XCTUnwrap(Int(version))
            let states = try profile.states.map { try BlockState(identifier: $0) }
            var cursor = 0
            XCTAssertEqual(profile.updates.count, 4320)
            XCTAssertEqual(profile.placements.count, 14400)
            for target in profile.targets {
                for direction in sides {
                    for neighbour in profile.neighbours {
                        let actual = try JavaChestConnections.updated(states[target], direction: direction, neighbour: states[neighbour], dataVersion: version)
                        let expected = states[Int(profile.updates[cursor])]
                        cursor += 1
                        guard actual == expected else {
                            return XCTFail("Native \(version): \(states[target]), \(direction), \(states[neighbour]): \(actual) != \(expected)")
                        }
                        count += 1
                    }
                }
            }
            cursor = 0
            for target in profile.placed {
                for right in profile.neighbours {
                    for left in profile.neighbours {
                        let state = states[target]
                        let facing = try XCTUnwrap(state.properties["facing"].flatMap(BlockDirection.init(rawValue:)))
                        let actual = try JavaChestConnections.placement(state, dataVersion: version) { $0 == facing.rotatedY(1) ? states[right] : states[left] }
                        let expected = states[Int(profile.placements[cursor])]
                        cursor += 1
                        guard actual == expected else {
                            return XCTFail("Native \(version): \(state), right \(states[right]), left \(states[left]): \(actual) != \(expected)")
                        }
                        count += 1
                    }
                }
            }
        }
        XCTAssertEqual(count, 56_160)
    }

    func testPlacementPreservesForeignPropertiesAndDoesNotReadAnUnusedSide() throws {
        let state = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "true", "foreign": "untouched"])
        let result = try JavaChestConnections.placement(state, dataVersion: 3955) {
            guard $0 == .east else { throw WorldError.invalid("Unused neighbour was read") }
            return try BlockCatalog.resolve("chest[facing=north]")
        }
        XCTAssertEqual(result.properties["type"], "left")
        XCTAssertEqual(result.properties["waterlogged"], "true")
        XCTAssertEqual(result.properties["foreign"], "untouched")
        for version in [0, 3956, 9999] { XCTAssertThrowsError(try JavaChestConnections.placement(state, dataVersion: version) { _ in .air }) }
        for key in ["facing", "type"] {
            var fields = state.properties
            fields[key] = "unknown"
            XCTAssertThrowsError(try JavaChestConnections.placement(BlockState(name: state.name, properties: fields), dataVersion: 3955) { _ in .air })
        }
        XCTAssertFalse(JavaChestConnections.kinds.contains("minecraft:ender_chest"))
        XCTAssertFalse(JavaChestConnections.kinds.contains("mod:chest"))
    }

    func testReconciliationRestoresAnIncomingHalfAndSeparatesIncompatiblePairsWithoutChangingNativeUpdates() throws {
        for version in [3700, 3837, 3955] {
            for kind in JavaChestConnections.kinds {
                for facing in BlockDirection.horizontal {
                    let left = BlockState(name: kind, properties: ["facing": facing.rawValue, "type": "left", "waterlogged": "true", "foreign": "kept"])
                    let right = BlockState(name: kind, properties: ["facing": facing.rawValue, "type": "right", "waterlogged": "true", "foreign": "kept"])
                    let single = BlockState(name: kind, properties: ["facing": facing.rawValue, "type": "single", "waterlogged": "true", "foreign": "kept"])
                    let direction = facing.rotatedY(1)
                    XCTAssertEqual(try JavaChestConnections.reconciled(single, direction: direction, neighbour: right, dataVersion: version), left)
                    XCTAssertEqual(try JavaChestConnections.reconciled(single, direction: direction.opposite, neighbour: left, dataVersion: version), right)
                    XCTAssertEqual(try JavaChestConnections.reconciled(left, direction: direction, neighbour: right, dataVersion: version), left)
                    XCTAssertEqual(try JavaChestConnections.updated(left, direction: direction, neighbour: single, dataVersion: version), left)
                    let turned = BlockState(name: kind, properties: ["facing": facing.opposite.rawValue, "type": "right"])
                    for neighbour in [single, left, turned, .air] {
                        XCTAssertEqual(try JavaChestConnections.reconciled(left, direction: direction, neighbour: neighbour, dataVersion: version), single)
                    }
                    XCTAssertEqual(try JavaChestConnections.reconciled(left, direction: facing, neighbour: .air, dataVersion: version), left)
                    let unknown = BlockState(name: kind, properties: ["facing": facing.rawValue, "type": "unknown"])
                    XCTAssertThrowsError(try JavaChestConnections.reconciled(left, direction: direction, neighbour: unknown, dataVersion: version))
                }
            }
        }
    }

    func testReplacementReadsOnlyThePreviousPartnerAndFreshPlacementKeepsItsUnusedSideUnread() throws {
        let single = try BlockCatalog.resolve("chest[facing=north]")
        let left = try BlockCatalog.resolve("chest[facing=north,type=left]")
        let right = try BlockCatalog.resolve("chest[facing=north,type=right]")
        for (previous, partner, side, expected) in [(left, right, BlockDirection.east, left), (right, left, .west, right), (.air, single, .east, left)] {
            let result = try JavaChestConnections.placement(single, replacing: previous, dataVersion: 3955) { direction in
                guard direction == side else { throw WorldError.invalid("An unused neighbour must not be read") }
                return partner
            }
            XCTAssertEqual(result, expected)
        }
    }
}
