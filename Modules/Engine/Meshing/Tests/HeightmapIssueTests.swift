import Assets
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

final class HeightmapIssueTests: XCTestCase {
    func testUnavailableSavedHeightmapKeepsGeometryAndReportsItsReasonWithWeatherFromBlocks() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 0, z: 8)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        let page = SectionPage(y: 0, palette: [.air, try BlockCatalog.resolve("stone")], indices: indices)
        let reason = "Chunk 0, 0: Invalid yPos in saved MOTION_BLOCKING heightmap; heights are unavailable"
        var column = ChunkColumn(
            address: point.column, dataVersion: 3955, sections: [0: page], sourceBytes: 1, fingerprint: 1,
            biomes: [0: BiomePage(palette: ["minecraft:plains"], indices: Array(repeating: 0, count: 64))], motionBlockingIssue: reason)
        let fallback = TerrainMesher.build(column, neighbors: [point.column: column], materials: materials)
        XCTAssertFalse(fallback.opaque.isEmpty)
        XCTAssertTrue(fallback.issues.contains(reason))
        let rain = try XCTUnwrap(fallback.weather.first { $0.cell == 136 })
        XCTAssertEqual(rain.height, 1)
        XCTAssertTrue(rain.valid)
        column.motionBlockingIssue = nil
        let healthy = TerrainMesher.build(column, neighbors: [point.column: column], materials: materials)
        XCTAssertEqual(
            healthy.opaque.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] },
            fallback.opaque.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] })
        XCTAssertEqual(healthy.weather, fallback.weather)
        XCTAssertFalse(healthy.issues.contains(reason))
    }
}
