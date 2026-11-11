import Assets
import Meshing
import WorldModel
import XCTest

final class TerrainNeighborhoodTests: XCTestCase {
    func testDistantColumnsAndDuplicateCenterDoNotChangeTheImmediateNeighborhoodMesh() {
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let center = ColumnAddress(x: -2, z: -3)
        func column(_ address: ColumnAddress, x: Int) -> ChunkColumn {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[x + 4 * 16 + 8 * 256] = 1
            let page = SectionPage(y: -1, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
            return ChunkColumn(address: address, dataVersion: 3955, sections: [-1: page], sourceBytes: 0, fingerprint: 17)
        }
        let source = column(center, x: 15)
        let neighbor = column(center.offset(1, 0), x: 0)
        let expected = TerrainMesher.build(source, neighbors: [neighbor.address: neighbor], materials: materials, merge: false)
        let exposed = TerrainMesher.build(source, neighbors: [:], materials: materials, merge: false)
        XCTAssertEqual(exposed.opaque.count, expected.opaque.count + 1)
        var broad = [center: source, neighbor.address: neighbor]
        for x in [-17, -2, 2, 19] {
            for z in [-20, -2, 0, 2, 21] {
                let address = center.offset(x, z)
                broad[address] = column(address, x: 7)
            }
        }
        let actual = TerrainMesher.build(source, neighbors: broad, materials: materials, merge: false)
        XCTAssertEqual(actual.opaque.withUnsafeBytes { Data($0) }, expected.opaque.withUnsafeBytes { Data($0) })
        XCTAssertEqual(actual.translucent.withUnsafeBytes { Data($0) }, expected.translucent.withUnsafeBytes { Data($0) })
        XCTAssertEqual(actual.approximateStates, expected.approximateStates)
        XCTAssertEqual(actual.issues, expected.issues)
        XCTAssertEqual(actual.minimumY, expected.minimumY)
        XCTAssertEqual(actual.maximumY, expected.maximumY)
    }
}
