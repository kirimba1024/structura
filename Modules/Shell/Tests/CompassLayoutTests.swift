import MapsCore
import Meshing
import Observation
import SwiftUI
import Synchronization
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class CompassLayoutTests: XCTestCase {
    func testIdleTicksAndInputMetadataDoNotInvalidateCameraPresentation() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        let changed = Mutex(0)
        withObservationTracking {
            _ = session.cameraPresentation
        } onChange: {
            changed.withLock { $0 += 1 }
        }
        for frame in 0..<1800 {
            let time = Double(frame) / 60
            session.camera.inputAt = time
            session.camera.keys.insert(ViewportKey.w)
            session.camera.keys.remove(ViewportKey.w)
            session.camera.speed = Double(frame % 10 + 1)
            session.tick(at: time, delta: 1.0 / 60, fast: false)
        }
        XCTAssertEqual(changed.withLock { $0 }, 0)
        XCTAssertEqual(session.cameraPresentation, CameraPresentation(FlightCamera()))
        await session.shutdown()
    }

    func testMovementAndAlignmentPublishThePoseInTheCallingTurn() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        for axis in BlockAxis.allCases {
            for positive in [false, true] {
                let changed = Mutex(0)
                withObservationTracking {
                    _ = session.cameraPresentation
                } onChange: {
                    changed.withLock { $0 += 1 }
                }
                session.camera.position += SIMD3(1, 2, 3)
                XCTAssertEqual(changed.withLock { $0 }, 1)
                session.camera.align(to: axis, positive: positive, time: 1)
                let pose = session.cameraPresentation
                XCTAssertEqual(pose.position, session.camera.position)
                XCTAssertEqual(pose.yaw, session.camera.yaw)
                XCTAssertEqual(pose.pitch, session.camera.pitch)
                XCTAssertEqual(pose.forward, session.camera.forward)
                let axes = CompassLayout.axes(camera: pose)
                let direct = CompassLayout.axes(camera: session.camera)
                XCTAssertEqual(axes.map(\.index), direct.map(\.index))
                XCTAssertEqual(axes.map(\.point), direct.map(\.point))
            }
        }
        let changed = Mutex(0)
        withObservationTracking {
            _ = session.cameraPresentation
        } onChange: {
            changed.withLock { $0 += 1 }
        }
        session.camera.turn(dx: 3, dy: -4, time: 2)
        XCTAssertEqual(changed.withLock { $0 }, 1)
        XCTAssertEqual(session.cameraPresentation, CameraPresentation(session.camera))
        await session.shutdown()
    }

    func testLookingAlongEachAxisUsesTheCorrectTowardOrAwaySymbol() {
        for (yaw, pitch, index, mark) in [
            (0.0, 0.0, 2, CompassAxis.Mark.away), (180, 0, 2, .toward),
            (-90, 0, 0, .away), (90, 0, 0, .toward), (0, -90, 1, .away), (0, 90, 1, .toward),
        ] {
            var camera = FlightCamera()
            camera.yaw = yaw
            camera.pitch = pitch
            let axes = CompassLayout.axes(camera: camera)
            XCTAssertEqual(axes.first { $0.index == index }?.mark, mark)
            XCTAssertTrue(axes.allSatisfy { $0.point.x.isFinite && $0.point.y.isFinite })
        }
    }

    func testRepeatedCompassAlignmentAlternatesBothSidesWithoutRememberingAnOldAxis() {
        for axis in BlockAxis.allCases {
            for requested in [false, true] {
                var camera = FlightCamera()
                let position = camera.position
                for click in 0..<6 {
                    camera.align(to: axis, positive: requested, toggle: true, time: Double(click))
                    let expected: Float = (click.isMultiple(of: 2) ? requested : !requested) ? -1 : 1
                    for component in 0..<3 { XCTAssertEqual(camera.forward[component], component == axis.index ? expected : 0, accuracy: 0.00001) }
                    XCTAssertEqual(camera.position, position)
                    XCTAssertEqual(camera.inputAt, Double(click))
                }
                camera.turn(dx: 123, dy: 54, time: 7)
                camera.align(to: axis, positive: requested, toggle: true, time: 8)
                XCTAssertEqual(camera.forward[axis.index], requested ? -1 : 1, accuracy: 0.00001)
                let other = BlockAxis.allCases[(axis.index + 1) % 3]
                camera.align(to: other, positive: true, toggle: true, time: 9)
                XCTAssertEqual(camera.forward[other.index], -1, accuracy: 0.00001)
            }
        }
    }

    func testAxisEndsStayOnTheirAxesAndMoveContinuouslyDuringAFullTurn() {
        for yaw in stride(from: 0.0, through: 360, by: 5) {
            for pitch in stride(from: -90.0, through: 90, by: 5) {
                var camera = FlightCamera()
                camera.yaw = yaw
                camera.pitch = pitch
                let axes = CompassLayout.axes(camera: camera)
                camera.yaw += 0.1
                let next = CompassLayout.axes(camera: camera)
                for axis in axes {
                    XCTAssertEqual(axis.point, axis.direction * 36)
                    XCTAssertLessThan(simd_distance(axis.point, next.first { $0.index == axis.index }!.point), 0.1)
                }
            }
        }
    }

    func testMapsFillTheirFixedColumnAtShortAndTallWindowSizes() {
        for height in [244.0, 340, 680, 850, 1200] {
            let layout = WorkspaceMapLayout(height: height)
            XCTAssertEqual(layout.surface + layout.slice * 2, height, accuracy: 0.001)
            XCTAssertGreaterThan(layout.surface, 0)
            XCTAssertGreaterThan(layout.slice, 0)
        }
    }

    func testOrientationGalleryRendersWithoutAWindow() throws {
        let angles = [(135.0, 20.0), (-90, 0), (90, 0), (0, -90), (0, 90), (0, 0), (180, 0), (45, 0)]
        let gallery = VStack(spacing: 0) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { column in
                        let angle = angles[row * 4 + column]
                        let camera = FlightCamera(yaw: angle.0, pitch: angle.1)
                        VStack(spacing: 4) {
                            AxisCompass(camera: camera).frame(width: 128, height: 128)
                            Text("\(Int(angle.0))° / \(Int(angle.1))°").font(.system(size: 12)).foregroundStyle(.white)
                        }.frame(width: 152, height: 160)
                    }
                }
            }
        }.background(Color(red: 0.25, green: 0.32, blue: 0.26))
        let host = NSHostingView(rootView: gallery)
        host.frame = NSRect(x: 0, y: 0, width: 608, height: 320)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("compass-directions.png"))
        }
        XCTAssertEqual(host.fittingSize, CGSize(width: 608, height: 320))
    }
}
