import AppKit
import Assets
import Document
import Maps
import MapsCore
import Meshing
import PixelUI
import Streaming
import WorldModel
import XCTest

@MainActor final class ReportedMapGapTests: XCTestCase {
    func testMountainAtNegativeXMatchesFreshProjectionAfterSliceAndCacheReuse() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_MAP_GAP_WORLD"], let output = environment["STRUCTURA_MAP_GAP_OUTPUT"] else {
            throw XCTSkip("Explicit read-only reproduction of the reported mountain gap")
        }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = WorldStore(world: URL(fileURLWithPath: path))
        await store.setCartographyCenter(.init(x: -8, z: 75))
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let position = SIMD3<Double>(-120.5, 168, 1215.5)
        let geometry = LocalMapGeometry.plane(at: position, height: .overworld, projection: .east, projects: true)
        let columns = geometry.columns
        var loaded = 0
        try await withThrowingTaskGroup(of: Bool.self) { group in
            var next = 0
            func schedule(_ address: ColumnAddress) { group.addTask { try await store.read(address) != nil } }
            while next < min(4, columns.count) {
                schedule(columns[next])
                next += 1
            }
            for try await present in group {
                if present { loaded += 1 }
                if next < columns.count {
                    schedule(columns[next])
                    next += 1
                }
            }
        }
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.append($0) }
        let slice = LocalMapGeometry.plane(at: position, height: .overworld, projection: .east, projects: false)
        await map.update(geometry: slice, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.waitUntilIdle()
        await map.update(geometry: geometry, view: DocumentView(), revision: 2, includeMarkers: false)
        await map.waitUntilIdle()
        let projected = try XCTUnwrap(frames.last)
        XCTAssertEqual(projected.geometry?.mode, .projection)
        let prepared = try await store.cartographyColumns(columns)
        let fresh = try MapProjectionRaster.build(geometry, columns: prepared, materials: materials)
        XCTAssertEqual(projected.known, fresh.known)
        XCTAssertEqual(projected.depths, fresh.depths)
        XCTAssertEqual(projected.pixels, fresh.pixels)
        let image = try XCTUnwrap(PixelImage.rgba(projected.pixels, width: projected.width, height: projected.height))
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("east-projection.png"))
        let heights = (1180..<1250).map { z -> [String: Int] in
            let pixel = geometry.coordinate(.init(x: -121, y: 80, z: z))
            return [
                "z": z, "depth": Int(projected.depths?[pixel.x + pixel.y * geometry.width] ?? -2),
                "known": Int(projected.known?[pixel.x + pixel.y * geometry.width] ?? 0),
            ]
        }
        try JSONSerialization.data(
            withJSONObject: ["loaded": loaded, "requested": columns.count, "prepared": prepared.count, "heights": heights],
            options: [.prettyPrinted, .sortedKeys]
        )
        .write(to: directory.appendingPathComponent("projection.json"))
        await map.finish()
        await overview.stop()
    }
}
