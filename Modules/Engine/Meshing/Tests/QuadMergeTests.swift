import MapsCore
import Meshing
import RenderStyle
import TestSupport
import Voxel
import XCTest

final class QuadMergeTests: XCTestCase {
    private func units(_ quads: [TerrainQuad]) -> [String: Int] {
        var result: [String: Int] = [:]
        for quad in quads {
            let face = Int(quad.surface >> 16 & 7)
            let x = Int(quad.position & 255)
            let y = Int(quad.position >> 8 & 65535) - 2048
            let z = Int(quad.position >> 24)
            let merged = quad.shape & 0x8000_0000 != 0
            let width = merged ? Int(quad.shape & 15) + 1 : 1
            let height = merged ? Int(quad.shape >> 4 & 15) + 1 : 1
            let shape = merged ? quad.shape >> 8 & 1 : quad.shape
            for v in 0..<height {
                for u in 0..<width {
                    let px = x + (face < 2 ? 0 : u)
                    let py = y + (face < 2 || face > 3 ? v : 0)
                    let pz = z + (face < 2 ? u : face < 4 ? v : 0)
                    result["\(px),\(py),\(pz):\(quad.surface):\(quad.tint):\(shape)", default: 0] += 1
                }
            }
        }
        return result
    }

    private func quad(face: Int, u: Int, v: Int, normal: Int, y: Int, surface: UInt32 = 0, tint: UInt32 = 0xffff_ffff, shape: UInt32 = 0) -> TerrainQuad {
        let px = face < 2 ? normal : u
        let py = face < 2 || face > 3 ? y + v : y + normal
        let pz = face < 2 ? u : face < 4 ? v : normal
        return TerrainQuad(
            position: UInt32(px) | UInt32(py + 2048) << 8 | UInt32(pz) << 24,
            surface: UInt32(face) << 16 | surface, tint: tint, shape: shape)
    }

    func testFullPlanesKeepAllSixFacesAndSectionLimits() {
        for section in [-64, -1, 0, 127] {
            let input = (0..<6).flatMap { face in
                (0..<16).flatMap { v in (0..<16).map { u in quad(face: face, u: u, v: v, normal: 15, y: section * 16) } }
            }
            let result = QuadMerge.merge(input)
            XCTAssertEqual(result.count, 6)
            XCTAssertTrue(result.allSatisfy { $0.shape == 0x8000_00ff })
            XCTAssertEqual(units(result), units(input))
        }
    }

    func testHolesMaterialsWaterAndModelsKeepTheirExactSurfaceMultiplicity() {
        var input: [TerrainQuad] = []
        for section in [-4, -1, 0, 7] {
            for face in 0..<6 {
                for normal in [0, 15] {
                    for v in 0..<16 {
                        for u in 0..<16 {
                            if (u * 3 + v * 7) % 11 == 0 { continue }
                            let water = face == 2 || face == 3
                            input.append(
                                quad(
                                    face: face, u: u, v: v, normal: normal, y: section * 16,
                                    surface: UInt32(u / 4) | (water ? 2 << 19 : 0), tint: v < 7 ? 0xff12_3456 : 0xffab_cdef, shape: water ? 1 : 0))
                        }
                    }
                }
            }
        }
        input.append(quad(face: 6, u: 2, v: 3, normal: 4, y: -16, surface: 1 << 22))
        input.append(quad(face: 3, u: 5, v: 6, normal: 7, y: -16, shape: 23))
        let result = QuadMerge.merge(input)
        XCTAssertEqual(units(result), units(input))
        XCTAssertLessThan(result.count, input.count)
        let reversed = QuadMerge.merge(Array(input.reversed()))
        XCTAssertEqual(result.map { [$0.position, $0.surface, $0.tint, $0.shape] }, reversed.map { [$0.position, $0.surface, $0.tint, $0.shape] })
        XCTAssertEqual(units(QuadMerge.merge(result)), units(input))
    }

    func testSavedLightFinishesTheOrderOnBothSidesOfTheRadixThreshold() throws {
        for count in [32_768, 32_770] {
            let input = (0..<count).map { index in
                TerrainQuad(
                    position: RenderPackPosition(UInt32(index / 2 & 15), Int32(index / 512), UInt32(index / 32 & 15)), surface: 3 << RenderTerrainFaceShift,
                    tint: .max, shape: 2, light: index % 2 == 0 ? 0xe0e0_e0e0 : 0x1010_1010)
            }
            let forward = QuadMerge.merge(input)
            let reversed = QuadMerge.merge(Array(input.reversed()))
            XCTAssertEqual(forward.count, count)
            XCTAssertEqual(
                forward.map { [$0.position, $0.surface, $0.shape, $0.tint, $0.light] },
                reversed.map { [$0.position, $0.surface, $0.shape, $0.tint, $0.light] })
            for pair in stride(from: 0, to: count, by: 2) {
                XCTAssertEqual(forward[pair].light, 0x1010_1010)
                XCTAssertEqual(forward[pair + 1].light, 0xe0e0_e0e0)
            }
            XCTAssertEqual(Set(forward.map(\.light)), [0x1010_1010, 0xe0e0_e0e0])
        }
    }

}
