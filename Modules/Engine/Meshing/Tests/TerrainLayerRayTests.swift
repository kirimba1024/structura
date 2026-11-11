import Meshing
import Voxel
import WorldModel
import XCTest

final class TerrainLayerRayTests: XCTestCase {
    func testTerrainRayKeepsThePointedFloorBelowAnotherGroundLayer() async throws {
        let column = cave()
        var ray = BlockRay(origin: SIMD3(0.5, 8.5, 0.5), direction: SIMD3(0, -1, 0))
        ray.terrain = true
        let point = try await ray.pick { $0 == column.address ? column : nil }
        XCTAssertEqual(point, BlockPosition(x: 0, y: 4, z: 0))
    }

    func testPointingAtAnAttachmentUsesItsLocalSupportBelowTheCeiling() async throws {
        let column = cave(log: true)
        var ray = BlockRay(origin: SIMD3(0.5, 8.5, 0.5), direction: SIMD3(0, -1, 0))
        ray.terrain = true
        let point = try await ray.pick { $0 == column.address ? column : nil }
        XCTAssertEqual(point, BlockPosition(x: 0, y: 4, z: 0))
    }

    private func cave(log: Bool = false) -> ChunkColumn {
        let rock = BlockState(name: "minecraft:netherrack", properties: [:])
        let stem = BlockState(name: "minecraft:crimson_stem", properties: ["axis": "y"])
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in 0...4 { indices[y * 256] = 1 }
        for y in 10...12 { indices[y * 256] = 1 }
        if log { for y in 5...7 { indices[y * 256] = 2 } }
        return ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, rock, stem], indices: indices)], sourceBytes: 0, fingerprint: 0)
    }
}
