import Meshing
import Observation
import PixelUI
import Rendering
import Synchronization
import WorldModel
import XCTest

@testable import Rendering
@testable import Shell

@MainActor final class CameraInteractionTests: XCTestCase {
    func testMouseBurstPublishesOncePerFrameAndPreservesClampedMotionAndCurrentKeys() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.input.active = true
        session.camera.pitch = 88
        var expected = session.camera
        let changes = Mutex(0)
        withObservationTracking {
            _ = session.cameraPresentation
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        for index in 0..<1000 {
            let dy = index.isMultiple(of: 2) ? 12.0 : -9.0
            expected.turn(dx: 0.125, dy: dy, time: Double(index))
            session.queueCameraTurn(dx: 0.125, dy: dy, time: Double(index))
        }
        XCTAssertEqual(changes.withLock { $0 }, 0)
        let pose = session.cameraPresentation
        let speedChanges = Mutex(0)
        withObservationTracking {
            _ = session.flightSpeed
        } onChange: {
            speedChanges.withLock { $0 += 1 }
        }
        session.camera.speed = 256
        session.camera.keys = [ViewportKey.w]
        XCTAssertEqual(session.flightSpeed, 256)
        XCTAssertEqual(speedChanges.withLock { $0 }, 1)
        XCTAssertEqual(session.cameraPresentation, pose)
        session.tick(at: 1001, delta: 0, fast: false)
        XCTAssertEqual(changes.withLock { $0 }, 1)
        XCTAssertEqual(session.camera.yaw, expected.yaw)
        XCTAssertEqual(session.camera.pitch, expected.pitch)
        XCTAssertEqual(session.camera.keys, [ViewportKey.w])
        XCTAssertEqual(session.camera.speed, 256)
        session.tick(at: 1002, delta: 0.01, fast: false)
        XCTAssertNotEqual(session.cameraPresentation.position, pose.position)
        for axis in 0..<3 {
            XCTAssertEqual(CameraValue.position(axis).value(session.cameraPresentation), session.camera.position[axis])
        }
        await session.shutdown()
    }

    func testFocusLossAndExplicitAngleRejectPendingMouseMovement() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        let original = session.cameraPresentation
        session.queueCameraTurn(dx: 100, dy: 50, time: 1)
        session.releaseInput()
        session.flushCameraTurn()
        XCTAssertEqual(session.cameraPresentation, original)
        session.queueCameraTurn(dx: 100, dy: 50, time: 2)
        session.rotateCamera(to: SIMD2(17.5, -30))
        session.flushCameraTurn()
        XCTAssertEqual(session.camera.yaw, 17.5)
        XCTAssertEqual(session.camera.pitch, -30)
        let position = session.camera.position
        CameraValue.yaw.rotate(541, in: session)
        XCTAssertEqual(session.camera.yaw, -179)
        XCTAssertEqual(session.camera.pitch, -30)
        CameraValue.pitch.rotate(150, in: session)
        XCTAssertEqual(session.camera.pitch, 90)
        XCTAssertEqual(session.camera.yaw, -179)
        XCTAssertEqual(session.camera.position, position)
        await session.shutdown()
    }

    func testTerrainOrderReusesStationaryAddressesUntilTheColumnSetChanges() {
        var order = TerrainDrawOrder()
        let columns = [ColumnAddress(x: -1, z: 0), .init(x: 0, z: 0), .init(x: 1, z: 0)]
        var visits = 0
        let counted = columns.lazy.map { address in
            visits += 1
            return address
        }
        let first = order.ordered(counted, at: SIMD3(7, 100, 8))
        XCTAssertEqual(first, [columns[1], columns[0], columns[2]])
        XCTAssertEqual(visits, columns.count)
        XCTAssertEqual(order.ordered(counted, at: SIMD3(7, 200, 8)), first)
        XCTAssertEqual(visits, columns.count)
        XCTAssertEqual(order.ordered(columns, at: SIMD3(24, 100, 8)), [columns[2], columns[1], columns[0]])
        order.invalidate()
        XCTAssertEqual(order.ordered([columns[0]], at: SIMD3(24, 100, 8)), [columns[0]])
        order.invalidate()
        XCTAssertTrue(order.ordered([ColumnAddress](), at: SIMD3(24, 100, 8)).isEmpty)
    }

    func testHUDPitchUsesVerticalDragAndYawKeepsHorizontalDragWithoutMovingTheCamera() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.camera.yaw = 73
        session.camera.pitch = 0
        let position = session.camera.position
        for step in 1...20 {
            CameraValue.pitch.drag(from: 0, translation: CGSize(width: 0, height: -step * 6), in: session)
        }
        XCTAssertEqual(session.camera.pitch, -30)
        XCTAssertGreaterThan(session.camera.forward.y, 0)
        XCTAssertEqual(session.camera.yaw, 73)
        CameraValue.pitch.drag(from: -30, translation: CGSize(width: 0, height: 240), in: session)
        XCTAssertEqual(session.camera.pitch, 30)
        XCTAssertLessThan(session.camera.forward.y, 0)
        CameraValue.pitch.drag(from: 30, translation: CGSize(width: 400, height: 0), in: session)
        XCTAssertEqual(session.camera.pitch, 30)
        CameraValue.pitch.drag(from: 30, translation: CGSize(width: 0, height: 1000), in: session)
        XCTAssertEqual(session.camera.pitch, 90)
        CameraValue.pitch.drag(from: 30, translation: CGSize(width: 0, height: -1000), in: session)
        XCTAssertEqual(session.camera.pitch, -90)
        CameraValue.yaw.drag(from: 73, translation: CGSize(width: 0, height: 240), in: session)
        XCTAssertEqual(session.camera.yaw, 73)
        XCTAssertEqual(session.camera.pitch, -90)
        CameraValue.yaw.drag(from: 73, translation: CGSize(width: 80, height: 0), in: session)
        XCTAssertEqual(session.camera.yaw, 93)
        XCTAssertEqual(session.camera.pitch, -90)
        XCTAssertEqual(session.camera.position, position)
        await session.shutdown()
    }
}
