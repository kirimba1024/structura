import Assets
import Darwin
import Foundation
import MapsCore
import Meshing
import WorldModel
import XCTest

final class MapPaletteMeasurementsTests: XCTestCase {
    func testPreparedPalettePreservesBiomeColorsAndFallbackAcrossSignedCoordinates() throws {
        let names = ["grass_block", "water", "oak_leaves", "birch_leaves", "stone"]
        let states = names.map { BlockState(name: "minecraft:" + $0, properties: [:]) }
        let biomes = BiomeColors(entries: [
            "minecraft:plains": .init(grass: 0xff30_8040, foliage: 0xff60_9030, water: 0xff80_4020),
            "minecraft:swamp": .init(grass: 0xff30_6040, foliage: 0xff70_6020, water: 0xff60_4020, swamp: true),
        ])
        let materials = MaterialLibrary(textures: [], layers: [:], biomes: biomes)
        let address = ColumnAddress(x: -1, z: -1)
        let page = SectionPage(y: 0, palette: states, indices: (0..<4096).map { UInt16(($0 + $0 / 256) % states.count) })
        let biomePage = BiomePage(palette: ["minecraft:plains", "minecraft:swamp", "example:unknown"], indices: (0..<64).map { UInt16($0 % 3) })
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, biomes: [0: biomePage])
        for projection in [OrthographicProjection.top, .bottom] {
            let geometry = MapGeometry(bounds: .init(.init(x: -16, y: 0, z: -16), .init(x: -1, y: 15, z: -1)), projection: projection, mode: .surface, plane: 0)
            let result = try MapSurfaceRaster.build(geometry, columns: [address: column], materials: materials, check: {})
            for y in 0..<geometry.height {
                for x in 0..<geometry.width {
                    let point = geometry.position(x: x, y: y, depth: 0)
                    let state = page.state(point.x & 15, point.y & 15, point.z & 15)
                    let base = state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : materials.material(state).tint
                    let tint = biomes.tint(state, biome: biomePage.name(point.x, point.y, point.z), x: point.x, z: point.z, otherwise: base)
                    let expected = materials.averageColor(for: state, face: projection.face, tint: tint)
                    let index = x + y * geometry.width
                    XCTAssertEqual(Array(result.pixels[index * 4..<index * 4 + 4]), [expected.x, expected.y, expected.z, 255])
                    XCTAssertEqual(result.depths[index], 0)
                    XCTAssertEqual(result.known?[index], 255)
                }
            }
        }
    }

    func testMeasure512SquareBiomeSurfaceAndPreservePixelDepthAndKnownData() throws {
        let grass = BlockState(name: "minecraft:grass_block", properties: [:])
        let biomes = BiomeColors(entries: ["minecraft:plains": .init(grass: 0xff40_8040, foliage: 0xff40_8040, water: 0xff80_4020)])
        let materials = MaterialLibrary(textures: [], layers: [:], biomes: biomes)
        let page = SectionPage(y: 0, palette: [grass], indices: Array(repeating: 0, count: 4096))
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -16..<16 {
            for x in -16..<16 {
                let address = ColumnAddress(x: x, z: z)
                columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
            }
        }
        let geometry = MapGeometry(bounds: .init(.init(x: -256, y: 0, z: -256), .init(x: 255, y: 15, z: 255)), projection: .top, mode: .surface, plane: 0)
        var samples: [Double] = []
        for pass in 0..<6 {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let result = try MapSurfaceRaster.build(geometry, columns: columns, materials: materials, check: {})
            if pass > 0 { samples.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000) }
            XCTAssertEqual(result.known, Data(repeating: 255, count: 512 * 512))
            XCTAssertTrue(result.depths.allSatisfy { $0 == 0 })
            XCTAssertEqual(result.pixels.count, 512 * 512 * 4)
            XCTAssertEqual(result.pixels.prefix(4), result.pixels.suffix(4))
        }
        print("MAP_PALETTE_CPU_MS=" + samples.map { String(format: "%.3f", $0) }.joined(separator: ","))
    }
}
