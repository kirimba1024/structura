import AppKit
import Maps
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapMiniViewportTests: XCTestCase {
    private let camera = SIMD3<Double>(469.2, 86.1, 419.8)
    private let size = CGSize(width: 320, height: 200)

    func testProjectionAndSliceKeepTheDisplayedViewportDespiteDifferentTerrainHeights() {
        for direction in [OrthographicProjection.north, .east] {
            for height in [80.0, 200, 320] {
                let maps = MapSession()
                maps.update(position: camera, sideVisible: true)
                let size = CGSize(width: 320, height: height)
                let projected = frame(direction, projects: true, maximum: 155)
                let slice = frame(direction, projects: false, maximum: 91)
                let before = maps.miniRegion(at: camera, projection: direction, size: size, frame: projected)
                let reframed = maps.miniRegion(at: camera, projection: direction, size: size, frame: slice)
                XCTAssertEqual(before, reframed, "Receiving a different terrain height must not reframe the map")
                for enabled in [false, true, false, true] {
                    maps.projectCrossSection(direction, enabled: enabled, region: before)
                    for replacement in [slice, projected, nil] {
                        let after = maps.miniRegion(at: camera, projection: direction, size: size, frame: replacement)
                        XCTAssertEqual(after, before)
                        XCTAssertEqual(after.coordinates(camera), before.coordinates(camera))
                    }
                    XCTAssertEqual(maps.crossSections.first { $0.projection == direction }?.projects, enabled)
                }
                let moved = camera + SIMD3(1, 0, 1)
                maps.update(position: moved, sideVisible: true)
                for replacement in [slice, projected, nil] {
                    let after = maps.miniRegion(at: moved, projection: direction, size: size, frame: replacement)
                    for axis in 0..<3 { XCTAssertEqual(after.center[axis] - before.center[axis], moved[axis] - camera[axis], accuracy: 1e-9) }
                    XCTAssertEqual(after.span, before.span)
                    XCTAssertEqual(after.height, before.height)
                }
            }
        }
    }

    func testFlightAcrossIcebergSectionsDoesNotReframeWhenTheirHeightOrCoverageChanges() {
        let positions = [SIMD3<Double>(3336.7, 73.3, -272.8), SIMD3(3344, 78.9, -283.2), SIMD3(3352.2, 85.1, -294.8), SIMD3(3371.5, 89.6, -316.8)]
        let maps = MapSession()
        for direction in [OrthographicProjection.north, .east] {
            let low = frame(direction, projects: true, maximum: 80)
            let high = frame(direction, projects: true, maximum: 160)
            for position in positions {
                maps.update(position: position, sideVisible: true)
                let before = maps.miniRegion(at: position, projection: direction, size: size, frame: low)
                XCTAssertEqual(before.center, position)
                for replacement in [high, nil, low] {
                    let after = maps.miniRegion(at: position, projection: direction, size: size, frame: replacement)
                    XCTAssertEqual(after, before)
                    XCTAssertEqual(after.coordinates(position), SIMD2(repeating: 0.5))
                }
            }
        }
    }

    func testSelectingTheCurrentProjectionModeDoesNotPinAnAutomaticViewport() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        let region = maps.miniRegion(at: camera, projection: .north, size: size)
        maps.projectCrossSection(.north, enabled: true, region: region)
        XCTAssertTrue(maps.miniCenters.isEmpty)
        XCTAssertTrue(maps.miniSpans.isEmpty)
    }

    func testLoupesKeepTheDisplayedCenterThroughBothZoomLimitsAndFrameReplacement() {
        for direction in [OrthographicProjection.north, .east] {
            let maps = MapSession()
            maps.update(position: camera, sideVisible: true)
            let projected = frame(direction, projects: true, maximum: 155)
            let slice = frame(direction, projects: false, maximum: 91)
            var region = maps.miniRegion(at: camera, projection: direction, size: size, frame: projected)
            for factor in [2.0, 0.5, 0.001, 2, 1_000_000, 0.5] {
                let before = region
                maps.zoomCrossSection(direction, factor: factor, region: before)
                region = maps.miniRegion(at: camera, projection: direction, size: size, frame: slice)
                XCTAssertEqual(region.center, before.center)
                XCTAssertEqual(region.span, min(LocalMapGeometry.span, max(16, before.span / factor)))
                XCTAssertEqual(region.height / region.span, Double(size.height / size.width), accuracy: 1e-12)
            }
        }
    }

    func testCenteringOneMiniMapKeepsItsZoomAndTheOtherMapsIndependent() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        let anchor = SIMD2<Double>(0.2, 0.7)
        let directions = [OrthographicProjection.top, .north, .east]
        for direction in directions {
            maps.navigateMini(.zoom(2), at: camera, projection: direction, size: size, anchor: anchor, frame: nil)
            maps.pan(CGSize(width: 60, height: -40), size: size, projection: direction)
        }
        for direction in directions {
            let others = directions.filter { $0 != direction }.map {
                maps.miniRegion(at: camera, projection: $0, size: size)
            }
            let span = maps.miniSpan(direction)
            maps.centerOnCamera(direction)
            let region = maps.miniRegion(at: camera, projection: direction, size: size)
            XCTAssertEqual(region.center, camera)
            XCTAssertEqual(region.coordinates(camera), SIMD2(repeating: 0.5))
            XCTAssertEqual(region.span, span)
            XCTAssertEqual(
                directions.filter { $0 != direction }.map {
                    maps.miniRegion(at: camera, projection: $0, size: size)
                }, others)
        }
    }

    func testCenteredMiniMapsFollowFlightBeyondWorldHeightWithoutChangingZoomOrMode() async {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        for direction in [OrthographicProjection.top, .north, .east] {
            maps.centerOnCamera(direction)
            let before = maps.miniRegion(at: camera, projection: direction, size: size)
            maps.zoomCrossSection(direction, factor: 2, region: before)
        }
        maps.projectCrossSection(.north, enabled: false, region: maps.miniRegion(at: camera, projection: .north, size: size))
        for position in [SIMD3<Double>(-300, 500, 200), SIMD3(400, -150, -600)] {
            maps.update(position: position, sideVisible: true)
            for direction in [OrthographicProjection.top, .north, .east] {
                let region = maps.miniRegion(
                    at: position, projection: direction, size: size, frame: direction == .top ? nil : frame(direction, projects: true, maximum: 91))
                XCTAssertEqual(region.center, position)
                XCTAssertEqual(region.coordinates(position), SIMD2(repeating: 0.5))
                XCTAssertEqual(region.span, 96)
            }
            XCTAssertFalse(maps.crossSections[0].projects)
        }
        await maps.retire().value
        XCTAssertTrue(maps.miniCenters.isEmpty)
        XCTAssertTrue(maps.miniSpans.isEmpty)
        let region = maps.miniRegion(at: SIMD3(8, 500, 8), projection: .north, size: size)
        XCTAssertLessThan(region.center.y, 500)
    }

    func testExpandedPlaneModesAndOppositeDirectionPreservePanZoomAndPlane() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: false)
        maps.shown = true
        maps.chooseMode(.projection)
        maps.setPlane(419)
        maps.scroll(.zoom(2), size: size, projection: .north, anchor: SIMD2(0.3, 0.8))
        maps.pan(CGSize(width: 35, height: -50), size: size, projection: .north)
        let before = maps.region(.north, size: size)
        for mode in [MapMode.slice, .projection, .slice] {
            maps.chooseMode(mode)
            XCTAssertEqual(maps.region(.north, size: size), before)
            XCTAssertEqual(maps.effectivePlane, 419)
        }
        maps.selectProjection(.south)
        XCTAssertEqual(maps.region(.south, size: size).center, before.center)
        XCTAssertEqual(maps.region(.south, size: size).span, before.span)
        XCTAssertEqual(maps.effectivePlane, 419)
    }

    func testExpandedCenteringUsesTheExactCameraPositionInEveryDirection() {
        let maps = MapSession()
        let position = SIMD3<Double>(-897.8, 500, 636)
        maps.update(position: position, sideVisible: false)
        maps.shown = true
        for direction in OrthographicProjection.allCases {
            maps.mode = .projection
            maps.projection = direction
            maps.pinnedCenter = SIMD3(40, 10, -70)
            let span = maps.region(direction).span
            maps.centerOnCamera()
            let region = maps.region(direction, size: size)
            XCTAssertEqual(region.center, position)
            XCTAssertEqual(region.coordinates(position), SIMD2(repeating: 0.5))
            XCTAssertEqual(maps.region(direction).span, span)
        }
    }

    func testInvalidOrEmptyMiniNavigationDoesNotPinOrPoisonTheViewport() {
        let maps = MapSession()
        maps.update(position: camera, sideVisible: true)
        let center = SIMD2<Double>(repeating: 0.5)
        for size in [CGSize.zero, CGSize(width: CGFloat.infinity, height: 200), CGSize(width: 320, height: CGFloat.nan)] {
            maps.navigateMini(.pan(SIMD2(10, 20)), at: camera, projection: .north, size: size, anchor: center, frame: nil)
            maps.navigateMini(.zoom(2), at: camera, projection: .north, size: size, anchor: center, frame: nil)
        }
        for anchor in [SIMD2<Double>(-1, 0.5), SIMD2(0.5, 2), SIMD2(.nan, 0.5)] {
            maps.navigateMini(.zoom(2), at: camera, projection: .north, size: size, anchor: anchor, frame: nil)
        }
        for motion in [MapScrollMotion.pan(.zero), .pan(SIMD2(.infinity, 0)), .zoom(1), .zoom(0), .zoom(.nan)] {
            maps.navigateMini(motion, at: camera, projection: .north, size: size, anchor: center, frame: nil)
        }
        XCTAssertTrue(maps.miniCenters.isEmpty)
        XCTAssertTrue(maps.miniSpans.isEmpty)
    }

    func testEverySidebarCenterButtonFitsAndExcludesUnderlyingMapClicksOffscreen() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.camera.position = SIMD3(-29_999_999, 319, -29_999_999)
        session.maps.update(position: session.camera.position, sideVisible: true)
        for height in [704.0, 320] {
            let host = NSHostingView(rootView: WorkspaceMaps(session: session, height: height).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: Appearance.mapWidth, height: height)
            await waitForLayout(host)
            await waitForLayout(host)
            let views = descendants(host)
            let inputs = views.compactMap { $0 as? MapScrollInput.Control }
            let centers = views.compactMap { $0 as? HoverHintTarget }.filter {
                $0.accessibilityHelp()?.hasPrefix("Center on current position\n") == true
            }
            XCTAssertEqual(inputs.count, 3)
            XCTAssertEqual(centers.count, 3)
            for center in centers {
                let rect = center.convert(center.bounds, to: host)
                XCTAssertTrue(host.bounds.contains(rect))
                XCTAssertEqual(rect.width, 28, accuracy: 0.5)
                let point = CGPoint(x: rect.midX, y: rect.midY)
                let input = try XCTUnwrap(inputs.first { $0.convert($0.bounds, to: host).contains(point) })
                let local = input.convert(point, from: host)
                XCTAssertTrue(input.exclusions.contains { $0.contains(local) }, "Center must not also select or teleport terrain")
            }
        }
        await session.shutdown()
    }

    private func frame(_ direction: OrthographicProjection, projects: Bool, maximum: Int) -> MapFrame {
        let geometry = LocalMapGeometry.plane(at: camera, height: .overworld, projection: direction, projects: projects)
        return MapFrame(
            origin: geometry.bounds.lower.column, width: geometry.width, pixels: Data(), loaded: 1, total: 1,
            geometry: geometry, occupiedHeight: WorldHeight(minimum: -64, height: maximum + 64))
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
