import Voxel
import Meshing
import MapsCore
import XCTest
import SwiftUI
import simd
@testable import Shell

@MainActor final class CompassLayoutTests: XCTestCase {
    func testLookingAlongEachAxisUsesTheCorrectTowardOrAwaySymbol() {
        for (yaw,pitch,index,mark) in [(0.0,0.0,2,CompassAxis.Mark.away),(180,0,2,.toward),
            (-90,0,0,.away),(90,0,0,.toward),(0,-90,1,.away),(0,90,1,.toward)] {
            var camera = FlightCamera(); camera.yaw = yaw; camera.pitch = pitch
            let axes = CompassLayout.axes(camera: camera)
            XCTAssertEqual(axes.first { $0.index == index }?.mark,mark)
            XCTAssertTrue(axes.allSatisfy { $0.point.x.isFinite && $0.point.y.isFinite })
        }
    }

    func testAxisEndsStayOnTheirAxesAndMoveContinuouslyDuringAFullTurn() {
        for yaw in stride(from: 0.0,through: 360,by: 5) { for pitch in stride(from: -90.0,through: 90,by: 5) {
            var camera = FlightCamera(); camera.yaw = yaw; camera.pitch = pitch
            let axes = CompassLayout.axes(camera: camera)
            camera.yaw += 0.1
            let next = CompassLayout.axes(camera: camera)
            for axis in axes {
                XCTAssertEqual(axis.point,axis.direction*36)
                XCTAssertLessThan(simd_distance(axis.point,next.first { $0.index == axis.index }!.point),0.1)
            }
        } }
    }

    func testMapsFillTheirFixedColumnAtShortAndTallWindowSizes() {
        for height in [244.0,340,680,850,1200] {
            let layout = WorkspaceMapLayout(height: height)
            XCTAssertEqual(layout.surface+layout.slice*2+MapCrossSection.headerHeight*2,height,accuracy: 0.001)
            XCTAssertGreaterThan(layout.surface,0); XCTAssertGreaterThan(layout.slice,0)
        }
    }

    func testOrientationGalleryRendersWithoutAWindow() throws {
        let angles = [(135.0,20.0),(-90,0),(90,0),(0,-90),(0,90),(0,0),(180,0),(45,0)]
        let gallery = VStack(spacing: 0) {
            ForEach(0..<2,id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<4,id: \.self) { column in
                        let angle = angles[row*4+column]
                        let camera = FlightCamera(yaw: angle.0,pitch: angle.1)
                        VStack(spacing: 4) {
                            AxisCompass(camera: camera).frame(width: 128,height: 128)
                            Text("\(Int(angle.0))° / \(Int(angle.1))°").font(.system(size: 12)).foregroundStyle(.white)
                        }.frame(width: 152,height: 160)
                    }
                }
            }
        }.background(Color(red: 0.25,green: 0.32,blue: 0.26))
        let host = NSHostingView(rootView: gallery)
        host.frame = NSRect(x: 0,y: 0,width: 608,height: 320)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds,to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent("compass-directions.png"))
        }
        XCTAssertEqual(host.fittingSize,CGSize(width: 608,height: 320))
    }
}
