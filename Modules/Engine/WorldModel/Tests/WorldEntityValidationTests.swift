import Foundation
import WorldModel
import XCTest

final class WorldEntityValidationTests: XCTestCase {
    func testValidationReturnsOrderedRootsAndPassengersWithoutChangingTypesOrContainerOwnership() throws {
        let child = node(x: 32.25)
        let root = node(x: 15.75, passengers: [child, child])
        let nodes = [root, node(x: -0.25), root]
        let values = try WorldEntity.validateRoots(nodes, dataVersion: 3955)
        XCTAssertEqual(values, try WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955))
        XCTAssertEqual(values.map(\.position.x), [15.75, 32.25, 32.25, -0.25, 15.75, 32.25, 32.25])
        XCTAssertEqual(values[1].containerColumn, ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(values[2].containerColumn, ColumnAddress(x: 0, z: 0))
        XCTAssertEqual(values[1].data["Foreign"], .long(9_007_199_254_740_993))
        XCTAssertEqual(values[1].data["Empty"], .list(type: 4, []))
    }

    func testValidationKeepsPlayerCoordinateDepthAndPayloadFailures() throws {
        for id in ["minecraft:player", "Player", "player"] {
            let player = node(x: 0, id: id)
            XCTAssertThrowsError(try WorldEntity.validateRoots([player]))
        }
        for x in [Double.nan, Double.infinity, 60_000_001] { XCTAssertThrowsError(try WorldEntity.validateRoots([node(x: x)])) }
        var deep = node(x: 0)
        for _ in 0..<33 { deep = node(x: 0, passengers: [deep]) }
        XCTAssertThrowsError(try WorldEntity.validateRoots([deep]))
        let large = node(x: 0, payload: Data(repeating: 0, count: (16 << 20) + 1))
        XCTAssertThrowsError(try WorldEntity.validateRoots([large]))
    }

    func testMeasuresValidationAgainstTheRemovedSecondRead() throws {
        for count in [0, 100, 5000] {
            let nodes = (0..<count).map { node(x: Double($0 % 16) + 0.25) }
            let baselineStart = ContinuousClock.now
            _ = try WorldEntity.validateRoots(nodes)
            let baseline = try WorldEntity.read(.list(type: 10, nodes))
            let old = baselineStart.duration(to: .now)
            let start = ContinuousClock.now
            let reused = try WorldEntity.validateRoots(nodes)
            let current = start.duration(to: .now)
            XCTAssertEqual(reused, baseline)
            print("AUD11-32 \(count) entities: validation + second read \(old), validation result \(current), retained entities \(reused.count)")
        }
    }

    private func node(x: Double, id: String = "minecraft:pig", passengers: [NBT] = [], payload: Data? = nil) -> NBT {
        var fields = NBTCompound([
            "id": .string(id), "Pos": .list(type: 6, [.double(x), .double(64), .double(0)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
        if let payload { fields["Payload"] = .bytes(payload) }
        return .compound(fields)
    }
}
