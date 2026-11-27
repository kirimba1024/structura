import Assets
import Meshing
import Minecraft
import RenderStyle
import WorldModel
import XCTest

final class TerrainLayoutTests: XCTestCase {
    func testPackedPositionsKeepTheExistingWireLayoutAtEverySectionBoundary() throws {
        for y in stride(from: -2048, through: 2047, by: 1) {
            for x in [0, 15] {
                for z in [0, 15] {
                    let packed = RenderPackPosition(UInt32(x), Int32(y), UInt32(z))
                    XCTAssertEqual(packed, UInt32(x) | UInt32(y + 2048) << 8 | UInt32(z) << 24)
                    XCTAssertEqual(Int(RenderPositionX(packed)), x)
                    XCTAssertEqual(Int(RenderPositionY(packed)), y)
                    XCTAssertEqual(Int(RenderPositionZ(packed)), z)
                    let quad = TerrainQuad(position: packed, surface: 3 << 16, tint: .max, shape: 0)
                    let face = try SurfaceMesh.unpack(quad, offset: .zero, models: [])
                    XCTAssertTrue(face.points.allSatisfy { $0.y == Float(y + 1) })
                }
            }
        }
        XCTAssertEqual(MemoryLayout<TerrainQuad>.stride, 20)
        XCTAssertEqual(MemoryLayout<ObjectQuad>.stride, 112)
    }

    func testHaloNeighborsStayInsideStorageForEveryBoundaryCell() {
        XCTAssertEqual(ChunkLayout.cells, 4096)
        XCTAssertEqual(SectionHalo.cells, 5832)
        for y in 0..<16 {
            for z in 0..<16 {
                for x in 0..<16 {
                    let center = x + 1 + (z + 1) * SectionHalo.side + (y + 1) * SectionHalo.layer
                    for offset in SectionHalo.neighbors {
                        XCTAssertTrue((0..<SectionHalo.cells).contains(center + offset))
                    }
                }
            }
        }
        XCTAssertEqual(SectionHalo.neighbors, [-1, 1, -324, 324, -18, 18])
    }

    func testTextureMipChainMatchesUploadDimensionsAndOriginalPixels() {
        let original = Array(repeating: UInt8(255), count: 1024)
        let levels = TextureMipmaps.build(original, preserveCoverage: true)
        XCTAssertEqual(levels.first, original)
        XCTAssertEqual(levels.map(\.count), [1024, 256, 64, 16, 4])
        XCTAssertEqual(levels.count, TexturePixels.mipLevels)
        for (index, pixels) in levels.enumerated() {
            let side = TexturePixels.side >> index
            XCTAssertEqual(pixels.count, side * side * 4)
        }
    }
}
