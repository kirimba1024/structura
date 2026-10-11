import Voxel
import Meshing
import MapsCore
import WorldModel
import Assets
@testable import WorldModel
import XCTest
@testable import Shell

final class ExactTerrainTopologyTests: XCTestCase {
    func testTintCachePreservesBiomeBordersHeightBandsAndBlockKinds() {
        let names = ["grass_block","short_grass","oak_leaves","vine","water","fern"]
        let states = [BlockState.air]+names.map { BlockState(name: "minecraft:"+$0,properties: [:]) }
        let colors = BiomeColors(entries: [
            "cold": .init(grass: 0xff16384a,foliage: 0xff19394b,water: 0xff1a3a4c),
            "warm": .init(grass: 0xff9b723d,foliage: 0xff9c733e,water: 0xff9d743f),
            "swamp": .init(grass: 1,foliage: 0xff447711,water: 0xff1188aa,swamp: true)
        ])
        let materials = MaterialLibrary(textures: [],layers: ["grass_block_top":1,"grass_block_side":2,"dirt":3],biomes: colors)
        let address = ColumnAddress(x: -1,z: -1),biomeNames = ["cold","warm","swamp","unknown"]
        let indices = (0..<4096).map { i in UInt16(i>>8 & 3 == 0 ? 1+(i & 15)%names.count : 0) }
        let page = SectionPage(y: -1,palette: states,indices: indices)
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for point in [address]+address.neighbors {
            let biome = BiomePage(palette: biomeNames,indices: (0..<64).map { UInt16(($0+abs(point.x)+abs(point.z))%4) })
            columns[point] = ChunkColumn(address: point,dataVersion: 3955,sections: point == address ? [-1:page] : [:],sourceBytes: 0,fingerprint: 0,biomes: [-1:biome])
        }
        let column = columns.removeValue(forKey: address)!
        let packet = TerrainMesher.build(column,neighbors: columns,materials: materials)
        for quad in packet.opaque+packet.translucent {
            let x = Int(quad.position & 255),y = Int(quad.position>>8 & 65535)-2048,z = Int(quad.position>>24)
            let state = states[Int(indices[x+z*16+(y & 15)*256])],material = materials.material(state)
            guard let kind = BiomeColors.kind(state) else { continue }
            if state.name == "minecraft:grass_block",quad.surface & 65535 != 1 { continue }
            let point = BlockPosition(x: address.x*16+x,y: y,z: address.z*16+z)
            let fallback = state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : material.tint
            let base = column.biomes![-1]!.name(point.x,point.y,point.z)
            var channels = SIMD3<Int>.zero
            for dz in -2...2 { for dx in -2...2 {
                let sample = BlockPosition(x: point.x+dx,y: y,z: point.z+dz)
                let source = sample.column == address ? column : columns[sample.column]
                let biome = source?.biomes?[-1]?.name(sample.x,y,sample.z) ?? base
                let tint: UInt32
                if let entry = colors.entries[biome] {
                    tint = kind == 0 ? entry.swamp ? BiomeColors.swampGrass(x: sample.x,z: sample.z) : entry.grass : kind == 1 ? entry.foliage : entry.water
                } else { tint = fallback }
                channels &+= SIMD3(Int(tint & 255),Int(tint>>8 & 255),Int(tint>>16 & 255))
            } }
            let expected = UInt32(channels.x/25) | UInt32(channels.y/25)<<8 | UInt32(channels.z/25)<<16 | 0xff000000
            XCTAssertEqual(quad.tint,expected,"\(state.name) at \(point)")
        }
    }

    func testSlopesTunnelsOverhangsAndThinSurfacesMatchEveryExposedVoxel() {
        let states = [BlockState.air]+["minecraft:stone","minecraft:dirt","minecraft:grass_block"].map { BlockState(name: $0,properties: [:]) }
        let materials = MaterialLibrary(textures: [],layers: [:])
        let offsets = [(-1,0,0),(1,0,0),(0,-1,0),(0,1,0),(0,0,-1),(0,0,1)]
        for scenario in 0..<4 {
            let pages = Dictionary(uniqueKeysWithValues: (-1...1).map { sy in
                (sy,SectionPage(y: sy,palette: states,indices: (0..<4096).map { i in
                    let x = i & 15,z = i>>4 & 15,y = sy*16+(i>>8),top = (x*3+z*5)%24-8
                    if scenario == 0 && y > top { return UInt16(0) }
                    if scenario == 1 && abs(y-2) < 3 && z > 4 && z < 10 { return UInt16(0) }
                    if scenario == 2 && y > 0 && y < 12 && x > 4 { return UInt16(0) }
                    if scenario == 3 && y != top { return UInt16(0) }
                    return UInt16(y == top ? 3 : y == top-1 ? 2 : 1)
                }))
            })
            func occupied(_ x: Int,_ y: Int,_ z: Int) -> Bool {
                guard (0..<16).contains(x),(0..<16).contains(z) else { return false }
                return (pages[floorDiv(y,16)]?.indices[x+z*16+(y & 15)*256] ?? 0) != 0
            }
            var expected = Set<String>()
            for y in -16..<32 { for z in 0..<16 { for x in 0..<16 where occupied(x,y,z) {
                for (face,delta) in offsets.enumerated() where !occupied(x+delta.0,y+delta.1,z+delta.2) {
                    expected.insert("\(x),\(y),\(z):\(face)")
                }
            } } }
            let column = ChunkColumn(address: ColumnAddress(x: -2,z: -3),dataVersion: 3955,sections: pages,sourceBytes: 0,fingerprint: 0)
            let packet = TerrainMesher.build(column,neighbors: [:],materials: materials)
            var actual = Set<String>()
            for quad in packet.opaque {
                let face = Int(quad.surface>>16 & 7),x = Int(quad.position & 255),y = Int(quad.position>>8 & 65535)-2048,z = Int(quad.position>>24)
                let merged = quad.shape & 0x80000000 != 0
                let width = merged ? Int(quad.shape & 15)+1 : 1,height = merged ? Int(quad.shape>>4 & 15)+1 : 1
                for v in 0..<height { for u in 0..<width {
                    let px = x+(face < 2 ? 0 : u),py = y+(face < 2 || face > 3 ? v : 0),pz = z+(face < 2 ? u : face < 4 ? v : 0)
                    actual.insert("\(px),\(py),\(pz):\(face)")
                } }
            }
            XCTAssertEqual(actual,expected,"Scenario \(scenario)")
        }
    }
}
