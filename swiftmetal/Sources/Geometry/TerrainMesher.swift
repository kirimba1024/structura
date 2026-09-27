import Foundation

struct TerrainQuad: Sendable {
    let position: UInt32
    let surface: UInt32
    let tint: UInt32
    let shape: UInt32
}

struct TerrainPacket: Sendable {
    let address: ColumnAddress
    let opaque: [TerrainQuad]
    let translucent: [TerrainQuad]
    let minimumY: Int
    let maximumY: Int
    let sourceFingerprint: UInt32
    let approximateStates: Set<String>
    var byteCount: Int { (opaque.count + translucent.count) * MemoryLayout<TerrainQuad>.stride }
}

enum TerrainMesher {
    private struct PaletteItem {
        let material: BlockMaterial
        let occlusion: UInt16
        let air: Bool
        let water: Bool
        let grass: Bool
    }

    static func build(_ column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) -> TerrainPacket {
        var opaque: [TerrainQuad] = [], translucent: [TerrainQuad] = [], approximations = Set<String>()
        opaque.reserveCapacity(16384)
        var fluids: [String: UInt16] = [:]
        var prepared: [ColumnAddress: [Int: [PaletteItem]]] = [:]
        let columns = [column] + Array(neighbors.values)
        for input in columns {
            prepared[input.address] = input.sections.mapValues { page in
                page.palette.map { state in
                    let material = materials.material(state)
                    var occlusion: UInt16 = state.isAir ? 0 : material.isOpaque ? 1 : 2
                    if material.isFluid {
                        if fluids[state.name] == nil { fluids[state.name] = UInt16(fluids.count + 3) }
                        occlusion = fluids[state.name]!
                    }
                    return PaletteItem(material: material, occlusion: occlusion, air: state.isAir,
                                       water: state.name == "minecraft:water", grass: state.name == "minecraft:grass_block")
                }
            }
        }
        for page in column.sections.values {
            for state in page.palette where !state.isAir {
                if materials.material(state).faces.contains(0) || ["stairs","slab","fence","pane","door","rail","snow","wall"].contains(where: state.name.contains) {
                    approximations.insert(state.name)
                }
            }
        }
        let offsets = [-1,1,-324,324,-18,18]
        for sy in column.sections.keys.sorted() {
            let page = column.sections[sy]!, palette = prepared[column.address]![sy]!
            if palette.allSatisfy(\.air) { continue }
            var halo = [UInt16](repeating: 0, count: 18*18*18)
            for input in columns {
                let dx = (input.address.x-column.address.x)*16, dz = (input.address.z-column.address.z)*16
                let xRange = max(0,-1-dx)..<min(16,17-dx), zRange = max(0,-1-dz)..<min(16,17-dz)
                for sourceY in (sy-1)...(sy+1) {
                    guard let source = input.sections[sourceY] else { continue }
                    let dy = (sourceY-sy)*16, lookup = prepared[input.address]![sourceY]!
                    for y in max(0,-1-dy)..<min(16,17-dy) {
                        for z in zRange { for x in xRange {
                            halo[(x+dx+1)+(z+dz+1)*18+(y+dy+1)*324] = lookup[Int(source.indices[x+z*16+y*256])].occlusion
                        } }
                    }
                }
            }
            for index in 0..<4096 {
                let item = palette[Int(page.indices[index])]
                if item.air { continue }
                let material = item.material, x = index & 15, z = (index >> 4) & 15, localY = index >> 8
                let center = x+1+(z+1)*18+(localY+1)*324
                let position = UInt32(x) | UInt32(sy*16+localY+2048)<<8 | UInt32(z)<<24
                if material.isCross {
                    for face in 6...7 { opaque.append(TerrainQuad(position: position, surface: UInt32(material.faces[0]) | UInt32(face)<<16 | 3<<19, tint: material.tint, shape: 0)) }
                    continue
                }
                let shape: UInt32 = item.water && halo[center+324] != item.occlusion ? 1 : 0
                for face in 0..<6 {
                    let other = halo[center+offsets[face]]
                    if other == 1 || (material.isFluid && other == item.occlusion) { continue }
                    let tint = item.grass && face == 3 ? MaterialLibrary.grassTint : material.tint
                    let quad = TerrainQuad(position: position, surface: UInt32(material.faces[face]) | UInt32(face)<<16 | material.kind<<19, tint: tint, shape: shape)
                    if material.isFluid { translucent.append(quad) } else { opaque.append(quad) }
                }
            }
        }
        return TerrainPacket(address: column.address, opaque: opaque, translucent: translucent,
                             minimumY: (column.sections.keys.min() ?? 0)*16, maximumY: ((column.sections.keys.max() ?? 0)+1)*16,
                             sourceFingerprint: column.fingerprint, approximateStates: approximations)
    }
}
