import WorldModel
import XCTest

final class BlockDirectionTests: XCTestCase {
    func testGpuFacesAndSavedMinecraftOrdinalsHaveExplicitOrders() {
        let faces: [BlockDirection] = [.west, .east, .down, .up, .north, .south]
        let ordinals: [BlockDirection] = [.down, .up, .north, .south, .west, .east]
        XCTAssertEqual(BlockDirection.faces, faces)
        for (index, direction) in faces.enumerated() {
            XCTAssertEqual(direction.faceIndex, index)
            XCTAssertEqual(BlockDirection(faceIndex: index), direction)
        }
        for (index, direction) in ordinals.enumerated() {
            XCTAssertEqual(direction.minecraftOrdinal, index)
            XCTAssertEqual(BlockDirection(minecraftOrdinal: index), direction)
        }
        for index in [-1, 6, Int.max] {
            XCTAssertNil(BlockDirection(faceIndex: index))
            XCTAssertNil(BlockDirection(minecraftOrdinal: index))
        }
    }

    func testNamesAndVectorsKeepTheirDirections() {
        let vectors: [SIMD3<Int>] = [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        for (direction, vector) in zip(BlockDirection.faces, vectors) {
            XCTAssertEqual(direction.vector, vector)
            XCTAssertEqual(BlockDirection(vector: vector), direction)
            XCTAssertEqual(BlockDirection(rawValue: direction.rawValue), direction)
            XCTAssertEqual(direction.opposite.vector, SIMD3(-vector.x, -vector.y, -vector.z))
        }
        XCTAssertNil(BlockDirection(vector: .zero))
        XCTAssertNil(BlockDirection(vector: SIMD3(1, 1, 0)))
        XCTAssertNil(BlockDirection(rawValue: "unknown"))
        XCTAssertEqual([BlockDirection.north, .east, .south, .west].map(\.quarterTurnsFromNorth), [0, 1, 2, 3])
        XCTAssertNil(BlockDirection.up.quarterTurnsFromNorth)
        XCTAssertNil(BlockDirection.down.quarterTurnsFromNorth)
    }

    func testQuarterTurnsFollowTheSameIntegerRotationForEveryFace() {
        for direction in BlockDirection.allCases {
            for turns in [Int.min, -9, -4, -1, 0, 1, 2, 3, 4, 9, Int.max] {
                var expected = direction
                for _ in 0..<((turns % 4 + 4) % 4) {
                    let vector = expected.vector
                    expected = BlockDirection(vector: SIMD3(-vector.z, vector.y, vector.x))!
                }
                XCTAssertEqual(direction.rotatedY(turns), expected)
            }
        }
    }
}
