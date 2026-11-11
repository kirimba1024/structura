import Streaming
import WorldModel
import XCTest

@testable import Shell

final class TerrainDemandTests: XCTestCase {
    func testThirtySecondsOfFlightWithinAColumnSubmitOneRequestAndCrossingSubmitsAnother() {
        var gate = TerrainRequestGate()
        var camera = FlightCamera(position: SIMD3(8, 80, 8), yaw: 0, pitch: 0, speed: 0.1)
        camera.keys = [ViewportKey.w]
        var requests: [ColumnAddress] = []
        for frame in 0..<1800 {
            XCTAssertTrue(camera.advance(seconds: 1.0 / 60, time: Double(frame) / 60, fast: false))
            let center = TerrainCoordinator.center(at: camera.position)
            if gate.accept(center, generation: 1) { requests.append(center) }
        }
        XCTAssertEqual(requests, [ColumnAddress(x: 0, z: 0)])
        camera.position.z = 16
        XCTAssertTrue(gate.accept(TerrainCoordinator.center(at: camera.position), generation: 1))
        camera.position.y = 1000
        XCTAssertFalse(gate.accept(TerrainCoordinator.center(at: camera.position), generation: 1))
    }

    func testReopenAndReturningToAnEarlierColumnCannotReuseThePreviousRequest() {
        var gate = TerrainRequestGate()
        let first = ColumnAddress(x: 0, z: 0)
        let next = ColumnAddress(x: 1, z: 0)
        XCTAssertTrue(gate.accept(first, generation: 1))
        XCTAssertFalse(gate.accept(first, generation: 1))
        XCTAssertTrue(gate.accept(first, generation: 2))
        XCTAssertTrue(gate.accept(next, generation: 2))
        XCTAssertTrue(gate.accept(first, generation: 2))
    }

    func testNegativeAndExactColumnBoundariesUseTheSameCenterAsTerrainAddresses() {
        for (x, expected) in [(0.0, 0), (15.999, 0), (16, 1), (-0.001, -1), (-16, -1), (-16.001, -2)] {
            let position = SIMD3<Double>(x, 80, x)
            let center = TerrainCoordinator.center(at: position)
            XCTAssertEqual(center, ColumnAddress(x: expected, z: expected))
            XCTAssertTrue(TerrainCoordinator.addresses(around: position, radius: 0).contains(center))
        }
    }
}
