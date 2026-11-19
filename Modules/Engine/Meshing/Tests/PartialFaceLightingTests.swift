import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest

final class PartialFaceLightingTests: XCTestCase {
    func testSlabCornersAgreeWithNativeAxisGradientsInBothSavedChannels() throws {
        struct Native: Decodable {
            struct Row: Decodable {
                private enum CodingKeys: String, CodingKey {
                    case upper, gradient, sky
                    case light240 = "light_240"
                }
                let upper: Bool
                let gradient: String
                let sky: Bool
                let light240: [Int]
            }
            private enum CodingKeys: String, CodingKey {
                case clientSHA256 = "client_sha256"
                case rows
            }
            let clientSHA256: String
            let rows: [Row]
        }
        let url = try TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeModelLighting1211.json")
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.rows.count, 12)
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 8, z: 8)
        for row in native.rows {
            let state = try BlockCatalog.resolve("stone_slab[type=" + (row.upper ? "top" : "bottom") + "]")
            let columns = field(state: state, point: point, face: 1, gradient: row.gradient, sky: row.sky)
            let quad = try face(columns, at: point, side: 1, materials: materials)
            let values = (0..<4).map { Int(quad.light >> ($0 * 8 + (row.sky ? 4 : 0)) & 15) }
            let expected = [1, 2, 3, 0].map { Int((Double(row.light240[$0]) / 16).rounded()) }
            XCTAssertEqual(values, expected, "\(row.gradient) upper=\(row.upper) sky=\(row.sky)")
            if row.gradient == "z" { XCTAssertEqual(values, [8, 0, 0, 8]) }
            if row.gradient == "y" { XCTAssertEqual(values, row.upper ? [4, 4, 8, 8] : [0, 0, 4, 4]) }
        }
    }

    func testSlabAndSnowUsePhysicalVertexHeightAcrossAllSideFacesAndSeams() throws {
        let materials = try TestResources.java1211Materials()
        let states =
            try ["stone_slab[type=bottom]", "stone_slab[type=top]"].map(BlockCatalog.resolve)
            + (1...7).map { try BlockCatalog.resolve("snow[layers=\($0)]") }
        let points = [
            BlockPosition(x: 8, y: 8, z: 8), .init(x: 15, y: 15, z: 15),
            .init(x: -1, y: -1, z: -1), .init(x: 511, y: 31, z: 511),
        ]
        for (index, state) in states.enumerated() {
            for side in [0, 1, 4, 5] {
                let point = points[(index + side) % points.count]
                for sky in [false, true] {
                    let columns = field(state: state, point: point, face: side, gradient: "y", sky: sky)
                    let quad = try face(columns, at: point, side: side, materials: materials)
                    let surface = try SurfaceMesh.unpack(quad, offset: .zero, models: materials.models?.quads ?? [])
                    for vertex in 0..<4 {
                        let corner = Int(RenderTerrainCorner(quad.surface, UInt32(vertex)))
                        let height = surface.points[vertex].y - Float(point.y)
                        let expected = Int((height * 8).rounded())
                        XCTAssertEqual(Int(quad.light >> (corner * 8 + (sky ? 4 : 0)) & 15), expected, "\(state.identifier), face \(side)")
                        XCTAssertEqual(quad.light >> (corner * 8 + (sky ? 0 : 4)) & 15, 0)
                    }
                }
            }
        }
    }

    func testKnownZeroConstantAndUnknownPartialFaceLightStayDistinct() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: -1, y: 15, z: -1)
        let slab = try BlockCatalog.resolve("stone_slab")
        for level: UInt8 in [0, 0x90, 0x09, 0xa7] {
            let columns = MeshColumnsFixture.columns([point: slab], around: point) { _ in level }
            let quad = try face(columns, at: point, side: 1, materials: materials)
            XCTAssertEqual(quad.savedLight, RenderUniformCornerLight(UInt32(level)))
        }
        var columns = field(state: slab, point: point, face: 1, gradient: "z", sky: true)
        columns[point.column.offset(1, 0)]?.light = nil
        let quad = try face(columns, at: point, side: 1, materials: materials)
        XCTAssertNil(quad.savedLight)
    }

    func testInsetSlabTopUsesItsOwnLightPlaneWithoutTreatingItAsACubeBoundary() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 15, y: 15, z: 15)
        let columns = MeshColumnsFixture.columns([point: try BlockCatalog.resolve("stone_slab")], around: point) {
            $0.y == point.y && $0.x == point.x + 1 ? 0xf0 : 0
        }
        let quad = try face(columns, at: point, side: 3, materials: materials)
        XCTAssertEqual(quad.savedLight, 0x0080_8000)
    }

    func testStateLuminanceAndInheritedModelAOChooseFlatWithoutInventingLight() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let stone = try BlockCatalog.resolve("stone")
        for (input, smooth) in [
            ("stone", true), ("sea_lantern", false), ("redstone_lamp[lit=false]", true),
            ("redstone_lamp[lit=true]", false), ("redstone_ore[lit=true]", false),
        ] {
            let state = try BlockCatalog.resolve(input)
            let states = [point: state, point + SIMD3(1, 1, 0): stone, point + SIMD3(1, 0, 1): stone]
            let columns = MeshColumnsFixture.columns(states, around: point) { _ in 0 }
            let quad = try face(columns, at: point, side: 1, materials: materials)
            let ambient = quad.surface >> RenderAmbientShift & 255
            XCTAssertEqual(ambient == 0, !smooth, input)
            XCTAssertEqual(quad.savedLight, 0, input)
            XCTAssertEqual(RenderBlock(state: state, materials: materials).luminance == 0, smooth, input)
        }
        let center = 9 + 9 * SectionHalo.side + 9 * SectionHalo.layer
        var samples = [UInt16](repeating: 0x100, count: SectionHalo.cells)
        samples[center] = 0x1f0
        let outside = center + 1
        samples[outside] = 0x103
        let flat = TerrainLighting.packed(
            face: 1, center: center, light: samples, halo: Array(repeating: 0, count: SectionHalo.cells), solid: [false], smooth: false)
        XCTAssertEqual(flat, 0x0303_0303)
        samples[outside] = 0
        XCTAssertNil(
            TerrainLighting.packed(
                face: 1, center: center, light: samples, halo: Array(repeating: 0, count: SectionHalo.cells), solid: [false], smooth: false))
    }

    private func field(state: BlockState, point: BlockPosition, face: Int, gradient: String, sky: Bool) -> [ColumnAddress: ChunkColumn] {
        let axis = face / 2
        let normal = face % 2 == 0 ? -1 : 1
        let origin = SIMD3(point.x, point.y, point.z)
        return MeshColumnsFixture.columns([point: state], around: point) { sample in
            let local = SIMD3(sample.x - origin.x, sample.y - origin.y, sample.z - origin.z)
            let level: UInt8
            if gradient == "constant" { level = 9 } else { level = local[axis] == normal && local[gradient == "z" ? 2 : 1] == 1 ? 15 : 0 }
            return sky ? level << 4 : level
        }
    }

    private func face(_ columns: [ColumnAddress: ChunkColumn], at point: BlockPosition, side: Int, materials: MaterialLibrary) throws -> TerrainQuad {
        let column = try XCTUnwrap(columns[point.column])
        let packet = TerrainMesher.build(column, neighbors: columns, materials: materials, cells: [point], merge: false)
        XCTAssertFalse(packet.issues.contains(TerrainPacket.unverifiedLightingIssue))
        return try XCTUnwrap(packet.opaque.first { Int($0.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask) == side })
    }
}
