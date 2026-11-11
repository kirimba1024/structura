import Assets
import Document
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapReuseMeasurementsTests: XCTestCase {
    func testMovingSurfacePreparationAgainstDirectRaster() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let page = SectionPage(y: 0, palette: [stone], indices: [UInt16](repeating: 0, count: 4096))
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -10...10 {
            for x in -10...10 {
                let address = ColumnAddress(x: x, z: z)
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 1)
            }
        }
        let materials = MaterialLibrary(textures: [], layers: [:])
        let cache = MapSurfaceCache()
        var directTimes: [Double] = []
        var reuseTimes: [Double] = []
        let first = geometry(0)
        let coldStart = ProcessInfo.processInfo.systemUptime
        _ = try cache.build(first, columns: columns, view: DocumentView(), materials: materials, check: {})
        let cold = (ProcessInfo.processInfo.systemUptime - coldStart) * 1000
        for index in 0..<20 {
            let geometry = geometry(index + 1)
            let points = Set(geometry.columns)
            let captured = columns.filter { points.contains($0.key) }
            func direct() throws -> ProjectedMap {
                let start = ProcessInfo.processInfo.systemUptime
                let result = try MapProjectionRaster.build(geometry, columns: captured, materials: materials)
                directTimes.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                return result
            }
            func reused() throws -> ProjectedMap {
                let start = ProcessInfo.processInfo.systemUptime
                let result = try cache.build(
                    geometry, columns: captured, view: DocumentView(), materials: materials, check: {})
                reuseTimes.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                return result
            }
            let a: ProjectedMap
            let b: ProjectedMap
            if index % 2 == 0 {
                a = try direct()
                b = try reused()
            } else {
                b = try reused()
                a = try direct()
            }
            XCTAssertEqual(a.pixels, b.pixels)
            XCTAssertEqual(a.depths, b.depths)
            XCTAssertEqual(a.known, b.known)
        }
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let stats = cache.statistics
        XCTAssertLessThanOrEqual(stats.entries, 2048)
        XCTAssertLessThanOrEqual(stats.bytes, 8 << 20)
        let report: [String: Any] = [
            "configuration": configuration,
            "scenario":
                "20 one-block pans; 272x272 blocks, step 2, 384 height; 441 synthetic stone columns; CPU raster only; alternating order",
            "direct_ms": directTimes, "reused_ms": reuseTimes, "cold_tiles_ms": cold,
            "tile_builds": stats.builds, "tile_hits": stats.hits, "tile_cache_bytes": stats.bytes,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let file = URL(fileURLWithPath: "/tmp/structura-map-reuse-\(configuration)-\(UUID().uuidString).json")
        try data.write(to: file)
        print("MAP_SURFACE_REPORT \(file.path)")
        let direct = directTimes.sorted()[10]
        let reused = reuseTimes.sorted()[10]
        print("MAP_SURFACE_REUSE direct median \(direct) ms, reused median \(reused) ms, cold tiles \(cold) ms")
    }

    private func geometry(_ offset: Int) -> MapGeometry {
        MapGeometry.viewport(
            center: SIMD3(Double(8 + offset), 64, 8), radius: 8, projection: .top, mode: .surface,
            plane: nil, worldHeight: .overworld, documentBounds: nil)
    }
}
