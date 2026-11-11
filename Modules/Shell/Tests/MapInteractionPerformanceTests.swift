import Assets
import MapsCore
import Meshing
import QuartzCore
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapInteractionPerformanceTests: XCTestCase {
    func testPanningDenseMap() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let session = DocumentSession(options: try LaunchOptions([]))
        let markers = session.maps.creatures
        defer { session.maps.creatures = markers }
        session.maps.shown = true
        session.maps.radius = 8
        session.maps.creatures = .dots
        let geometry = MapGeometry(
            bounds: BlockSelection(BlockPosition(x: -128, y: -64, z: -128), BlockPosition(x: 143, y: 319, z: 143)), projection: .top, mode: .surface, plane: 64)
        let entities = (0..<4096).map { index in
            MapEntity(name: "Creature", position: BlockPosition(x: (index % 64) * 4 - 128, y: 64, z: (index / 64) * 4 - 128))
        }
        let frame = MapFrame(
            origin: ColumnAddress(x: -8, z: -8), width: 272, pixels: Data(repeating: 128, count: 272 * 272 * 4), loaded: 289, total: 289, geometry: geometry,
            entities: entities)
        let image = try XCTUnwrap(PixelImage.rgba(frame.pixels, width: 272, height: 272))
        let host = NSHostingView(
            rootView: MapCanvas(session: session, frame: frame, image: image, projection: .top, usesMetal: false).frame(width: 640, height: 480))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        var samples: [Double] = []
        for index in 0..<24 {
            let start = CACurrentMediaTime()
            session.maps.pinnedCenter = SIMD3(Double(index), 64, Double(index))
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: bitmap)
            samples.append((CACurrentMediaTime() - start) * 1000)
        }
        let sorted = samples.sorted()
        print("MAP_PAN 4096 markers, 640x480, 24 frames: median \(sorted[12]) ms, p95 \(sorted[22]) ms")
        if let path = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] {
            let directory = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let report: [String: Any] = [
                "scope": "4096 synthetic creature dots, 640x480, 24 pan frames; headless NSHostingView cacheDisplay, no window or present",
                "milliseconds": samples, "median_ms": sorted[12], "p95_ms": sorted[22],
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
                to: directory.appendingPathComponent("map-markers.json"))
            try bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("map-markers.png"))
        }
        XCTAssertTrue(samples.allSatisfy(\.isFinite))
    }
}
