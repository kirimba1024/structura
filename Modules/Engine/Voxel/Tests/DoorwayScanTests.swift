import Synchronization
import WorldModel
import XCTest

@testable import Voxel

final class DoorwayScanTests: XCTestCase {
    func testOnlyKnownLowerDoorsWithHorizontalFacingBecomeDoorways() throws {
        let palette: [BlockState] = [
            .air,
            .init(name: "minecraft:oak_door", properties: ["half": "lower", "facing": "north"]),
            .init(name: "minecraft:oak_door", properties: ["half": "upper", "facing": "north"]),
            .init(name: "mod:wide_door", properties: ["half": "lower", "facing": "west"]),
            .init(name: "minecraft:oak_trapdoor", properties: ["half": "lower", "facing": "north"]),
            .init(name: "mod:wide_door", properties: ["half": "lower", "facing": "up"]),
        ]
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(6, 1, 1), palette: palette, indices: [1, 2, 3, 4, 5, BlockClipboard.omitted], objects: [])
        var scan = DoorwayScan(value, occupied: [true, true, true, true, true, false])
        let first = try XCTUnwrap(scan.next(check: {}))
        let second = try XCTUnwrap(scan.next(check: {}))
        XCTAssertEqual(first.position, .zero)
        XCTAssertEqual(first.facing, .north)
        XCTAssertEqual(second.position, BlockPosition(x: 2, y: 0, z: 0))
        XCTAssertEqual(second.facing, .west)
        XCTAssertNil(scan.next(check: {}))
    }

    func testApproachesKeepBothSidesDistancesAndHeadroomInOrder() {
        let door = Doorway(position: BlockPosition(x: 2, y: 3, z: 4), paletteIndex: 0, facing: .east)
        let expected = [(1, 3), (1, 4), (0, 3), (0, 4), (3, 3), (3, 4), (4, 3), (4, 4)].map { BlockPosition(x: $0.0, y: $0.1, z: 4) }
        XCTAssertEqual(Array(door.approaches), expected)
    }

    func testCancellationIsCheckedWhileSkippingCellsWithoutDoors() {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(128, 1, 128), palette: [.air], indices: [UInt32](repeating: 0, count: 16384), objects: [])
        var scan = DoorwayScan(value, occupied: [Bool](repeating: true, count: 16384))
        let checks = Mutex(0)
        XCTAssertThrowsError(
            try scan.next(check: {
                if checks.withLock({
                    $0 += 1
                    return $0
                }) == 3 {
                    throw CancellationError()
                }
            })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks.withLock { $0 }, 3)
    }
}
