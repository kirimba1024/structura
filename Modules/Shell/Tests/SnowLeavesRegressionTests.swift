import Assets
import Formats
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class SnowLeavesRegressionTests: XCTestCase {
    func testLeafBackFacesDoNotOverlapSnowFacesInTheSameDirection() throws {
        let materials = try TestResources.java1211Materials()
        let leaf = try BlockCatalog.resolve("minecraft:spruce_leaves")
        for layers in 1...8 {
            for axis in [0, 2] {
                let snow = try BlockCatalog.resolve("minecraft:snow[layers=\(layers)]")
                let size = axis == 0 ? SIMD3(2, 1, 1) : SIMD3(1, 1, 2)
                let value = BlockClipboard(dataVersion: 3955, size: size, palette: [leaf, snow], indices: [0, 1], objects: [])
                let mesh = try SurfaceMesh.build(value, materials: materials)
                let column = try XCTUnwrap(ClipboardColumns.build(value).values.first)
                let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
                let cached = try TerrainPacketCodec.decode(
                    XCTUnwrap(TerrainPacketCodec.encode(packet)), address: column.address, layerCount: materials.textures.count,
                    modelCount: materials.models?.quads.count ?? 0)
                XCTAssertEqual(packet.opaque.map(\.shape), cached.opaque.map(\.shape))
                let shared = mesh.faces.filter { $0.points.allSatisfy { abs($0[axis] - 1) < 0.00001 } }
                for i in shared.indices {
                    for j in shared.indices where j > i {
                        let a = shared[i].points
                        let b = shared[j].points
                        let na = simd_normalize(simd_cross(a[1] - a[0], a[2] - a[0]))
                        let nb = simd_normalize(simd_cross(b[1] - b[0], b[2] - b[0]))
                        guard simd_dot(na, nb) > 0.99 else { continue }
                        let u = axis == 0 ? 2 : 0
                        let v = 1
                        let overlapU = min(a.map { $0[u] }.max()!, b.map { $0[u] }.max()!) - max(a.map { $0[u] }.min()!, b.map { $0[u] }.min()!)
                        let overlapV = min(a.map { $0[v] }.max()!, b.map { $0[v] }.max()!) - max(a.map { $0[v] }.min()!, b.map { $0[v] }.min()!)
                        XCTAssertLessThanOrEqual(max(0, overlapU) * max(0, overlapV), 0.000001, "snow layers \(layers), axis \(axis)")
                    }
                }
            }
        }
    }

    func testCacheRejectsClippedFaceCoordinatesOutsideTheBlock() throws {
        let shape = TerrainFaceClip.flag | 31 << 5 | 16 << 15
        let packet = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: [TerrainQuad(position: 2048 << 8, surface: 5 << 16, tint: .max, shape: shape)], translucent: [], minimumY: 0,
            maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        XCTAssertThrowsError(try TerrainPacketCodec.decode(XCTUnwrap(TerrainPacketCodec.encode(packet)), address: packet.address, layerCount: 1))
    }
}
