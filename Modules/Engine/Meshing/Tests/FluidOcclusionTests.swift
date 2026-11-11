import Assets
import Meshing
import Voxel
import WorldModel
import XCTest

final class FluidOcclusionTests: XCTestCase {
    private let materials = MaterialLibrary(textures: [], layers: [:])

    func testDefaultMeshingKeepsTransparentFacesIndividuallySortable() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 2, 4),
            palette: [.air, .init(name: "minecraft:water", properties: ["level": "0"]), .init(name: "minecraft:stone", properties: [:])],
            indices: Array(repeating: 2, count: 16) + Array(repeating: 1, count: 16), objects: [])
        let columns = try ClipboardColumns.build(value)
        let column = try XCTUnwrap(columns[.init(x: 0, z: 0)])
        let merged = TerrainMesher.build(column, neighbors: columns, materials: materials)
        let units = TerrainMesher.build(column, neighbors: columns, materials: materials, merge: false)
        XCTAssertFalse(merged.translucent.isEmpty)
        XCTAssertEqual(merged.translucent.withUnsafeBytes { Data($0) }, units.translucent.withUnsafeBytes { Data($0) })
        XCTAssertLessThan(merged.opaque.count, units.opaque.count)
    }

    func testSourceFlowAndFallingFluidKeepTheirSurfaceUnderAnOverhangAcrossBoundaries() throws {
        for kind in ["water", "lava"] {
            for level in [0, 5, 8] {
                for origin in [BlockPosition.zero, .init(x: -2, y: -2, z: -2), .init(x: 14, y: 14, z: 14), .init(x: 510, y: 30, z: 510)] {
                    let value = fixture(kind, level: level)
                    let point = origin + SIMD3(1, 1, 1)
                    let columns = try ClipboardColumns.build(value, at: origin)
                    let packet = try XCTUnwrap(columns[point.column]).mesh(neighbors: columns, materials: materials)
                    let top = try XCTUnwrap(faces(packet, at: point).first { $0.surface >> 16 & 7 == 3 }, "\(kind) level \(level) at \(point)")
                    let face = try SurfaceMesh.unpack(top, offset: SIMD3(Float(point.column.x * 16), 0, Float(point.column.z * 16)), models: [])
                    let ceiling = Float(point.y + 1)
                    XCTAssertTrue(face.points.allSatisfy { $0.y > Float(point.y) && $0.y < ceiling })
                    let uncapped = try ClipboardColumns.build(fixture(kind, level: level, ceiling: false), at: origin)
                    let exposed = try XCTUnwrap(
                        faces(try XCTUnwrap(uncapped[point.column]).mesh(neighbors: uncapped, materials: materials), at: point).first {
                            $0.surface >> 16 & 7 == 3
                        })
                    XCTAssertEqual(top.shape, exposed.shape)
                    XCTAssertEqual(top.surface, exposed.surface)
                }
            }
        }
    }

    func testCeilingOnlyHidesAFluidSurfaceThatReachesItAtEveryCorner() throws {
        for kind in ["water", "lava"] {
            for liftedSides in 0...2 {
                var cells: [SIMD3<Int>: UInt32] = [:]
                for x in liftedSides == 2 ? [0, 2] : liftedSides == 1 ? [2] : [] {
                    for y in 1...2 { cells[SIMD3(x, y, 1)] = 1 }
                }
                let value = fixture(kind, level: 0, cells: cells)
                let point = BlockPosition(x: 1, y: 1, z: 1)
                let columns = try ClipboardColumns.build(value)
                let packet = try XCTUnwrap(columns[point.column]).mesh(neighbors: columns, materials: materials)
                let top = faces(packet, at: point).first { $0.surface >> 16 & 7 == 3 }
                XCTAssertEqual(top == nil, liftedSides == 2, "\(kind), lifted sides \(liftedSides)")
                if liftedSides == 1 {
                    let face = try SurfaceMesh.unpack(try XCTUnwrap(top), offset: .zero, models: [])
                    XCTAssertEqual(face.points.map(\.y).max(), 2)
                    XCTAssertLessThan(try XCTUnwrap(face.points.map(\.y).min()), 2)
                }
            }
        }
    }

    func testSameFluidColumnsAndOpaqueSideOrBottomStillCullInternalFaces() throws {
        for kind in ["water", "lava"] {
            let value = fixture(kind, level: 0, cells: [SIMD3(1, 2, 1): 1, SIMD3(2, 1, 1): 2, SIMD3(1, 0, 1): 2])
            let point = BlockPosition(x: 1, y: 1, z: 1)
            let columns = try ClipboardColumns.build(value)
            let packet = try XCTUnwrap(columns[point.column]).mesh(neighbors: columns, materials: materials)
            XCTAssertEqual(Set(faces(packet, at: point).map { $0.surface >> 16 & 7 }), [0, 4, 5])
        }
    }

    private func fixture(_ kind: String, level: Int, ceiling: Bool = true, cells: [SIMD3<Int>: UInt32] = [:]) -> BlockClipboard {
        var indices = [UInt32](repeating: 0, count: 27)
        indices[1 + 1 * 3 + 1 * 9] = 1
        if ceiling { indices[1 + 1 * 3 + 2 * 9] = 2 }
        for (point, id) in cells { indices[point.x + point.z * 3 + point.y * 9] = id }
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 3),
            palette: [.air, .init(name: "minecraft:" + kind, properties: ["level": String(level)]), .init(name: "minecraft:gravel", properties: [:])],
            indices: indices, objects: [])
    }

    private func faces(_ packet: TerrainPacket, at point: BlockPosition) -> [TerrainQuad] {
        (packet.opaque + packet.translucent).filter {
            Int($0.position & 255) == point.x & 15 && Int($0.position >> 8 & 65535) - 2048 == point.y && Int($0.position >> 24) == point.z & 15
        }
    }
}

extension ChunkColumn {
    fileprivate func mesh(neighbors: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) -> TerrainPacket {
        TerrainMesher.build(self, neighbors: neighbors, materials: materials, merge: false)
    }
}
