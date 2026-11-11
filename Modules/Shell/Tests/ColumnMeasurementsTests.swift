import Assets
import Diagnostics
import MapsCore
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ColumnMeasurementsTests: XCTestCase {
    func testReadOnlyColumnStorageAndReadyComputation() throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_COLUMN_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_COLUMN_WORLD to run this optional fixture scenario")
        }
        let world = URL(fileURLWithPath: path)
        let reader = AnvilReader(world: world)
        let materials = MaterialLibrary(textures: [], layers: [:])
        var columns: [ColumnAddress: ChunkColumn] = [:]
        var readTimes: [Double] = []
        let before = ProcessMemory.read()
        for z in -4..<4 {
            for x in -4..<4 {
                let address = ColumnAddress(x: -23 + x, z: -23 + z)
                let started = ProcessInfo.processInfo.systemUptime
                if let column = try reader.read(address) { columns[address] = column }
                readTimes.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            }
        }
        XCTAssertEqual(columns.count, 64)
        let after = ProcessMemory.read()
        let bytes = columns.values.map(\.byteCount).sorted()
        let sections = columns.values.reduce(0) { $0 + $1.sections.count }
        let oldIndices = sections * 4096 * MemoryLayout<UInt16>.stride
        var meshTimes: [Double] = []
        var rasterTimes: [Double] = []
        let center = ColumnAddress(x: -23, z: -23)
        let column = try XCTUnwrap(columns[center])
        let neighbors = columns.filter { center.neighbors.contains($0.key) }
        let geometry = MapGeometry(
            bounds: .init(.init(x: -27 * 16, y: -64, z: -27 * 16), .init(x: -20 * 16 + 15, y: 319, z: -20 * 16 + 15)), projection: .north, mode: .projection,
            plane: 0)
        for _ in 0..<20 {
            let started = ProcessInfo.processInfo.systemUptime
            let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials)
            meshTimes.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            XCTAssertGreaterThan(packet.opaque.count + packet.translucent.count, 0)
            let rasterStarted = ProcessInfo.processInfo.systemUptime
            let raster = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
            rasterTimes.append((ProcessInfo.processInfo.systemUptime - rasterStarted) * 1000)
            XCTAssertTrue(raster.depths.contains { $0 >= 0 })
        }
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let report: [String: Any] = [
            "configuration": configuration, "columns": columns.count, "sections": sections,
            "column_bytes": bytes, "unpacked_index_bytes": oldIndices, "read_ms": readTimes,
            "mesh_ms": meshTimes, "north_raster_ms": rasterTimes, "rss_before": before?.fields ?? [:], "rss_after": after?.fields ?? [:],
            "scope": "64 read-only real columns, no resource textures, 20 ready single-column meshes and North projections, OS cache uncontrolled",
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let name = ProcessInfo.processInfo.environment["STRUCTURA_COLUMN_LABEL"] ?? "current"
        let file = URL(fileURLWithPath: "/tmp/structura-columns-\(name)-\(configuration).json")
        try data.write(to: file)
        print("COLUMN_REPORT \(file.path)")
    }
}
