import Assets
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapCartographyPerformanceTests: XCTestCase {
    func testTwoPlanesDuringFlightAndColorChangesReuseWorldData() async throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let materials = try path == nil ? MaterialLibrary(textures: [], layers: [:]) : TestResources.materials()
        let start = path == nil ? SIMD3<Double>(8, 60, 8) : SIMD3<Double>(-371, 128, -371)
        let positions = (0..<24).map { start + SIMD3(Double($0), Double($0), Double($0)) }
        let store = WorldStore(world: world)
        var addresses = Set<ColumnAddress>()
        for position in positions {
            for direction in [OrthographicProjection.north, .east] {
                addresses.formUnion(LocalMapGeometry.plane(at: position, height: .overworld, projection: direction).columns)
            }
            let center = ColumnAddress(x: floorDiv(Int(position.x.rounded(.down)), 16), z: floorDiv(Int(position.z.rounded(.down)), 16))
            for z in -6...6 { for x in -6...6 { addresses.insert(center.offset(x, z)) } }
        }
        for address in addresses.sorted() { _ = try await store.read(address) }
        let draft = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: draft) }
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let maps = MapSession()
        for plane in maps.crossSections { plane.projects = false }
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        let before = await store.statistics()
        let volumeBefore = await store.cartographyStatistics()
        var milliseconds: [Double] = []
        for position in positions {
            let start = ProcessInfo.processInfo.systemUptime
            maps.update(position: position, sideVisible: true)
            await maps.waitUntilIdle()
            milliseconds.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            XCTAssertEqual(maps.crossSections[0].frame?.geometry?.plane, Int(position.z.rounded(.down)))
            XCTAssertEqual(maps.crossSections[1].frame?.geometry?.plane, Int(position.x.rounded(.down)))
        }
        let ready = try XCTUnwrap(maps.frame)
        let lookupStart = ProcessInfo.processInfo.systemUptime
        var readyCount = 0
        for index in 0..<1000 {
            maps.radius = (Double([192, 384, 768, 1024][index % 4]) / 16 - 1) / 2
            let region = maps.region(.top)
            if let frame = maps.frame, frame.region.span >= region.span, frame.renderID == ready.renderID { readyCount += 1 }
        }
        let lookupMS = (ProcessInfo.processInfo.systemUptime - lookupStart) * 1000 / 1000
        XCTAssertGreaterThanOrEqual(readyCount, 1000)
        let readyBytes = ready.pixels.count + (ready.textures?.byteCount ?? 0)
        XCTAssertLessThanOrEqual(readyBytes, 32 << 20)
        let frames = maps.crossSections.compactMap(\.frame)
        let originalImage = try XCTUnwrap(maps.image)
        let colorStart = ProcessInfo.processInfo.systemUptime
        maps.colorStyle = MapColorStyle(coloring: .height, contours: true)
        await maps.waitUntilIdle()
        let coloringMS = (ProcessInfo.processInfo.systemUptime - colorStart) * 1000
        XCTAssertFalse(originalImage === maps.image)
        XCTAssertEqual(maps.crossSections.compactMap { $0.frame?.revision }, frames.map(\.revision))
        let after = await store.statistics()
        let volumeAfter = await store.cartographyStatistics()
        XCTAssertEqual(before.reads, after.reads)
        XCTAssertEqual(before.decodes, after.decodes)
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let stats = await maps.surfaceStatistics()
        let report: [String: Any] = [
            "scenario":
                "24 sequential one-block XYZ moves; Surface + XY and ZY; 384-block world height; predecoded columns; headless publication, no GPU present",
            "world": path == nil ? "synthetic fixture" : "temporary copy A",
            "configuration": configuration, "prepared_columns": addresses.count,
            "first_ms": milliseconds[0], "moving_ms": Array(milliseconds.dropFirst()), "height_contours_ms": coloringMS,
            "new_reads": after.reads - before.reads, "new_decodes": after.decodes - before.decodes,
            "retained_volume_decodes": volumeAfter.decodes - volumeBefore.decodes,
            "surface_builds": stats?.builds ?? 0, "surface_hits": stats?.hits ?? 0,
            "ready_view_lookup_mean_ms": lookupMS, "ready_frame_bytes": readyBytes,
            "surface_bytes": stats?.bytes ?? 0, "os": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        let file = URL(fileURLWithPath: "/tmp/structura-cartography-flight-\(configuration).json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: file)
        print("MAP_CARTOGRAPHY_REPORT \(file.path)")
        await maps.retire().value
    }
}
