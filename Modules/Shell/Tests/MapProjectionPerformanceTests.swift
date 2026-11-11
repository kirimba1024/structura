import Assets
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapProjectionPerformanceTests: XCTestCase {
    func testFullRadiusSideProjectionPreparation() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let leaves = BlockState(name: "minecraft:oak_leaves", properties: [:])
        let solid = SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))
        let canopy = SectionPage(y: 4, palette: [BlockState.air, leaves], indices: (0..<4096).map { UInt16($0 % 7 == 0 ? 1 : 0) })
        let geometry = LocalMapGeometry.plane(at: SIMD3(8, 128, 8), height: .overworld, projection: .north, projects: true)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in geometry.columns {
            columns[address] = ChunkColumn(
                address: address, dataVersion: 3955, sections: [0: solid, 1: solid, 2: solid, 3: solid, 4: canopy], sourceBytes: 0, fingerprint: 0)
        }
        let materials = MaterialLibrary(textures: [], layers: [:])
        let start = ProcessInfo.processInfo.systemUptime
        let result = try MapProjectionRaster.build(geometry, columns: columns, materials: materials)
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        XCTAssertEqual(result.pixels.count, 1024 * 384 * 4)
        XCTAssertEqual(result.depths.filter { $0 >= 0 }.count, 1024 * 80)
        print("MAP_R32_SIDE_COLD_MS \(elapsed)")
        try "\(elapsed)".write(toFile: "/tmp/structura-projection-cold-ms.txt", atomically: true, encoding: .utf8)
    }
}
