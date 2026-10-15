import Assets
import Foundation
import MapsCore
import Meshing
import WorldModel
import XCTest

final class MapSurfaceKnowledgeTests: XCTestCase {
    private let materials = MaterialLibrary(
        textures: [TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(20), 180, 40, 255] })], layers: ["stone": 0])
    private let address = ColumnAddress(x: -1, z: -1)
    private let bounds = BlockSelection(.init(x: -16, y: -16, z: -16), .init(x: -1, y: 15, z: -1))

    private func tile() -> MapOverviewColumn {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var ground = [UInt16](repeating: 0, count: 4096)
        for z in 0..<16 { for x in 0..<16 { ground[x + z * 16] = 1 } }
        ground[1 + 16] = 0
        ground[15 + 15 * 16] = 0
        var upper = [UInt16](repeating: 0, count: 4096)
        for z in 0..<2 { for x in 0..<2 { upper[x + z * 16] = 1 } }
        upper[2] = 1
        upper[2 + 8 * 256] = 2
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [
            -1: SectionPage(y: -1, palette: [.air, stone], indices: ground),
            0: SectionPage(y: 0, palette: [.air, .omitted, stone], indices: upper)
        ], sourceBytes: 0, fingerprint: 0)
        var colors: [BlockState: UInt32] = [:]
        return MapOverviewColumn.build(column, materials: materials, colors: &colors, includeVolume: false)
    }

    func testHistoryPreservesUnknownRaysKnownEmptyAndExactHitsAfterEncoding() throws {
        let tile = try PropertyListDecoder().decode(MapOverviewColumn.self, from: PropertyListEncoder().encode(tile()))
        let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .surface, plane: 0)
        for native in [false, true] {
            let frame = try MapHistoryRaster.build([tile], geometry: geometry, materials: materials, check: {}, nativeTextures: native)
            let known = try XCTUnwrap(frame.known)
            XCTAssertEqual(known.filter { $0 == 0 }.count, 4)
            for (x, z) in [(0, 0), (1, 1)] {
                XCTAssertEqual(known[x + z * 16], 0)
                XCTAssertNil(frame.exactPosition(x: (Double(x) + 0.5) / 16, z: (Double(z) + 0.5) / 16))
                let pixel = (x * frame.pixelScale + z * frame.pixelScale * frame.imageWidth) * 4
                XCTAssertEqual(Array(frame.pixels[pixel..<pixel + 4]), [0, 0, 0, 0])
            }
            XCTAssertEqual(known[255], 255)
            XCTAssertNil(frame.exactPosition(x: 15.5 / 16, z: 15.5 / 16))
            XCTAssertEqual(frame.exactPosition(x: 2.5 / 16, z: 0.5 / 16), .init(x: -14, y: 8, z: -16))
            if native {
                let textures = try XCTUnwrap(frame.textures)
                XCTAssertEqual(textures.indices[0], 0)
                XCTAssertGreaterThan(textures.indices[2], 0)
            }
        }
    }

    func testOverviewAveragesOnlyKnownSamplesAndLeavesEntirelyUnknownCellsUncovered() throws {
        for step in [2, 3] {
            let geometry = MapGeometry(bounds: bounds, projection: .top, mode: .surface, plane: 0, step: step)
            let frame = try MapHistoryRaster.build([tile()], geometry: geometry, materials: materials, check: {}, nativeTextures: true)
            XCTAssertTrue(frame.isApproximate)
            XCTAssertEqual(frame.known?.first, step == 2 ? 0 : 255)
            let expected: [UInt8]
            if step == 2 { expected = [0, 0, 0, 0] }
            else {
                let color = materials.averageColor(for: .init(name: "minecraft:stone", properties: [:]))
                expected = [color.x, color.y, color.z, 255]
            }
            XCTAssertEqual(Array(frame.pixels.prefix(4)), expected)
            XCTAssertNil(frame.exactPosition(x: 0.5, z: 0.5))
        }
    }
}
