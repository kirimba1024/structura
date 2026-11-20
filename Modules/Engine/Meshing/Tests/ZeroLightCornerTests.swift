import Assets
import Foundation
import RenderStyle
import TestSupport
import WorldModel
import XCTest

@testable import Meshing

final class ZeroLightCornerTests: XCTestCase {
    private struct Capture: Decodable {
        struct Row: Decodable {
            let block: String
            let face: String
            let center: UInt8
            let outside: UInt8
            let sides: UInt8
            let sky240: [Int]
            let block240: [Int]
            private enum CodingKeys: String, CodingKey {
                case block, face, center, outside, sides
                case sky240 = "sky_240"
                case block240 = "block_240"
            }
        }
        let minecraft: String
        let clientSHA256: String
        let rows: [Row]
        private enum CodingKeys: String, CodingKey {
            case minecraft, rows
            case clientSHA256 = "client_sha256"
        }
    }

    func testAllSixCubeFacesMatchNativeZeroFallbackAndBothLightChannels() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeZeroLightCorners1211", withExtension: "json", subdirectory: "Fixtures"))
        let native = try JSONDecoder().decode(Capture.self, from: Data(contentsOf: url))
        XCTAssertEqual(native.minecraft, "1.21.1")
        XCTAssertEqual(native.clientSHA256, "499f6897d1837516680f3114072d8106e11c9adcd933fe5cf051b551089b0c99")
        XCTAssertEqual(native.rows.count, 84)
        let materials = try TestResources.java1211Materials()
        let names = ["west", "east", "down", "up", "north", "south"]
        let offsets: [SIMD3<Int>] = [SIMD3(-1, 0, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1), SIMD3(0, 0, 1)]
        let center = 9 + 9 * SectionHalo.side + 9 * SectionHalo.layer
        let positions = [BlockPosition(x: 8, y: 8, z: 8), .init(x: 15, y: 15, z: 15), .init(x: -1, y: -1, z: -1)]
        var checked = 0
        for (index, row) in native.rows.enumerated() {
            let face = try XCTUnwrap(names.firstIndex(of: row.face))
            let normal = SectionHalo.neighbors[face]
            var light = [UInt16](repeating: UInt16(row.sides) | 256, count: SectionHalo.cells)
            light[center] = UInt16(row.center) | 256
            light[center + normal] = UInt16(row.outside) | 256
            let packed = try XCTUnwrap(
                TerrainLighting.packed(face: face, center: center, light: light, halo: Array(repeating: 0, count: SectionHalo.cells), solid: [false]))
            let point = positions[index % positions.count]
            let columns = MeshColumnsFixture.columns([point: BlockState(name: row.block, properties: [:])], around: point) {
                $0 == point ? row.center : $0 == point + offsets[face] ? row.outside : row.sides
            }
            let column = try XCTUnwrap(columns[point.column])
            let packet = TerrainMesher.build(column, neighbors: columns, materials: materials, merge: false, check: {})
            let quad = try XCTUnwrap((packet.opaque + packet.translucent).first { Int($0.surface >> 16 & 7) == face })
            XCTAssertEqual(row.sky240.count, 4)
            XCTAssertEqual(row.block240.count, 4)
            for corner in 0..<4 {
                let expectedSky = UInt32((Double(row.sky240[corner]) / 16).rounded())
                let expectedBlock = UInt32((Double(row.block240[corner]) / 16).rounded())
                for actual in [packed, try XCTUnwrap(quad.savedLight)] {
                    XCTAssertEqual(actual >> (corner * 8 + 4) & 15, expectedSky, "\(row.block):\(row.face),\(row.center),\(row.outside),\(row.sides)")
                    XCTAssertEqual(actual >> (corner * 8) & 15, expectedBlock)
                }
            }
            checked += 1
        }
        XCTAssertEqual(checked, 84)
        print("STRUCTURA_ZERO_LIGHT_CORNERS=native_cases=84,direct_and_meshed=true,channels=2,faces=6")
    }

    func testKnownZeroRemainsZeroAndMissingSamplesDoNotBorrowBrightCenterLight() {
        let center = 9 + 9 * SectionHalo.side + 9 * SectionHalo.layer
        let halo = [UInt32](repeating: 0, count: SectionHalo.cells)
        var light = [UInt16](repeating: 256, count: SectionHalo.cells)
        light[center] = 0x1f0
        XCTAssertEqual(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false]), 0)
        light[center + 1] = 0
        XCTAssertNil(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false]))
        light[center + 1] = 0x1f0
        XCTAssertEqual(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false]), 0xf0f0_f0f0)
        light = [UInt16](repeating: 0, count: SectionHalo.cells)
        light[center + 1] = 0x1f0
        XCTAssertEqual(TerrainLighting.packed(face: 1, center: center, light: light, halo: halo, solid: [false]), 0xf0f0_f0f0)
    }
}
