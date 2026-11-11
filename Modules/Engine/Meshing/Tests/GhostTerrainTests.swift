import Assets
import Meshing
import Voxel
import WorldModel
import XCTest
import simd

final class GhostTerrainTests: XCTestCase {
    func testReplacementExposesAllSixNeighborFacesIncludingChunkSeam() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let paint = BlockState(name: "minecraft:ancient_debris", properties: [:])
        for x in [8, 15] {
            let center = BlockPosition(x: x, y: 8, z: 8)
            let neighbors = [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)].map { center + $0 }
            var values: [ColumnAddress: [UInt16]] = [:]
            for p in neighbors + [center] { values[p.column, default: [UInt16](repeating: 0, count: 4096)][p.index] = p == center ? 2 : 1 }
            let columns = values.mapValues { SectionPage(y: 0, palette: [.air, stone, paint], indices: $0) }.map { address, page in
                (address, ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0))
            }
            let original = Dictionary(uniqueKeysWithValues: columns)
            let geometry = try PreviewBlocks.build(
                changed: [center], columns: original, origin: .zero,
                materials: MaterialLibrary(textures: [], layers: [:]), check: {})
            var faces = Set<String>()
            for i in stride(from: 0, to: geometry.vertices.count, by: 6) {
                let face = Array(geometry.vertices[i..<i + 6])
                guard face.allSatisfy({ Int($0.texture.w) & 3 == 2 }) else { continue }
                let points = face.map { SIMD3($0.position.x, $0.position.y, $0.position.z) - SIMD3<Float>(center.vector) }
                guard points.allSatisfy({ $0.min() >= 0 && $0.max() <= 1 }) else { continue }
                for axis in 0..<3 where points.allSatisfy({ $0[axis] == points[0][axis] }) { faces.insert("\(axis):\(Int(points[0][axis]))") }
            }
            XCTAssertEqual(faces, ["0:0", "0:1", "1:0", "1:1", "2:0", "2:1"])
            XCTAssertEqual(original[center.column]?.sections[0]?.state(x & 15, 8, 8), paint)
            XCTAssertTrue(neighbors.allSatisfy { geometry.replacedBlocks.contains($0) })
        }
    }

    func testDistantBrushRayAndMissingColumnAreBoundedWithoutInventingAir() async throws {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [40: SectionPage(y: 40, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        var ray = BlockRay(origin: SIMD3(0.5, 1200, 0.5), direction: SIMD3(0, -1, 0))
        let short = try await ray.pick { _ in column }
        XCTAssertNil(short)
        ray.maximumDistance = 1024
        let far = try await ray.pick { _ in column }
        XCTAssertEqual(far, .init(x: 0, y: 640, z: 0))
        ray.stopsAtUnavailable = true
        let missing = try await ray.pick { _ in nil }
        XCTAssertNil(missing)
    }
}
