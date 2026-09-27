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
    var minimumY: Int
    var maximumY: Int
    let sourceFingerprint: UInt32
    var approximateStates: Set<String>
    var objects: [ObjectQuad] = []
    var byteCount: Int { (opaque.count + translucent.count) * MemoryLayout<TerrainQuad>.stride + objects.count*MemoryLayout<ObjectQuad>.stride }
}

enum TerrainMesher {
    static func build(_ column: ChunkColumn,neighbors: [ColumnAddress:ChunkColumn],materials: MaterialLibrary) -> TerrainPacket {
        var opaque: [TerrainQuad] = [], translucent: [TerrainQuad] = [], approximations = Set<String>()
        opaque.reserveCapacity(16384)
        var joins: [UInt32] = [0], fluids: [String:UInt32] = [:]
        let grassLayer = materials.layers["grass_block_top"]
        var blocks = [RenderBlock.air], states: [BlockState:UInt32] = [:]
        var prepared: [ColumnAddress:[Int:[UInt32]]] = [:]
        let columns = [column]+neighbors.keys.sorted().compactMap { neighbors[$0] }
        for input in columns {
            var pages: [Int:[UInt32]] = [:]
            for (y,page) in input.sections {
                pages[y] = page.palette.map { state in
                    let id: UInt32
                    if let ready = states[state] { id = ready }
                    else {
                        id = UInt32(blocks.count); states[state] = id
                        let block = RenderBlock(state: state,materials: materials)
                        blocks.append(block)
                        if block.kind == 2 {
                            let fluid = block.water ? "minecraft:water" : state.name
                            if fluids[fluid] == nil { fluids[fluid] = UInt32(fluids.count+1) }
                            joins.append(fluids[fluid]!)
                        } else { joins.append(0) }
                    }
                    if input.address == column.address && blocks[Int(id)].approximate { approximations.insert(state.name) }
                    return id
                }
            }
            prepared[input.address] = pages
        }
        let offsets = [-1,1,-324,324,-18,18]
        for sy in column.sections.keys.sorted() {
            let page = column.sections[sy]!, palette = prepared[column.address]![sy]!
            if palette.allSatisfy({ blocks[Int($0)].isAir }) { continue }
            var halo = [UInt32](repeating: 0,count: 18*18*18)
            for input in columns {
                let dx = (input.address.x-column.address.x)*16, dz = (input.address.z-column.address.z)*16
                let xRange = max(0,-1-dx)..<min(16,17-dx), zRange = max(0,-1-dz)..<min(16,17-dz)
                for sourceY in (sy-1)...(sy+1) {
                    guard let source = input.sections[sourceY] else { continue }
                    let dy = (sourceY-sy)*16, lookup = prepared[input.address]![sourceY]!
                    for y in max(0,-1-dy)..<min(16,17-dy) { for z in zRange { for x in xRange {
                        halo[(x+dx+1)+(z+dz+1)*18+(y+dy+1)*324] = lookup[Int(source.indices[x+z*16+y*256])]
                    } } }
                }
            }
            for index in 0..<4096 {
                let id = palette[Int(page.indices[index])], block = blocks[Int(id)]
                if block.isAir { continue }
                let x = index & 15, z = (index>>4)&15, y = sy*16+(index>>8)
                let center = x+1+(z+1)*18+((index>>8)+1)*324
                if block.contained && (0..<6).allSatisfy({ blocks[Int(halo[center+offsets[$0]])].occlusion[$0^1] == .full }) { continue }
                let position = UInt32(x) | UInt32(y+2048)<<8 | UInt32(z)<<24
                func hidden(_ face: Int,_ coverage: FaceMask) -> Bool {
                    let otherID = halo[center+offsets[face]], other = blocks[Int(otherID)]
                    return other.occlusion[face^1].contains(coverage) ||
                        (block.kind == 2 && joins[Int(otherID)] == joins[Int(id)] && other.boundary[face^1].contains(coverage))
                }
                if let material = block.fallback {
                    if material.isCross {
                        for face in 6...7 { opaque.append(TerrainQuad(position: position,surface: UInt32(material.faces[0]) | UInt32(face)<<16 | 3<<19,tint: material.tint,shape: 0)) }
                        continue
                    }
                    let shape: UInt32 = block.water && !blocks[Int(halo[center+324])].water ? 1 : 0
                    for face in 0..<6 where !hidden(face,.full) {
                        let tint = material.faces[face] == grassLayer ? MaterialLibrary.grassTint : material.tint
                        let quad = TerrainQuad(position: position,surface: UInt32(material.faces[face]) | UInt32(face)<<16 | block.kind<<19,tint: tint,shape: shape)
                        if block.kind == 2 { translucent.append(quad) } else { opaque.append(quad) }
                    }
                } else {
                    let seed = seed(x: column.address.x*16+x,y: y,z: column.address.z*16+z)
                    for (part,group) in block.groups.enumerated() {
                        let model = group.choose(seed &+ UInt64(part) &* 0x9e3779b97f4a7c15)
                        for face in model.faces {
                            if let side = face.cull, hidden(side,face.coverage) { continue }
                            let quad = TerrainQuad(position: position,surface: UInt32(face.texture) | UInt32(face.direction)<<16 | block.kind<<19,
                                tint: face.tinted ? block.tint : 0xffffffff,shape: face.shape)
                            if block.kind == 2 { translucent.append(quad) } else { opaque.append(quad) }
                        }
                    }
                }
            }
        }
        return TerrainPacket(address: column.address,opaque: opaque,translucent: translucent,
            minimumY: (column.sections.keys.min() ?? 0)*16,maximumY: ((column.sections.keys.max() ?? 0)+1)*16,
            sourceFingerprint: column.fingerprint,approximateStates: approximations)
    }

    static func seed(x: Int,y: Int,z: Int) -> UInt64 {
        var value = UInt64(truncatingIfNeeded: x) &* 0x9e3779b97f4a7c15 ^ UInt64(truncatingIfNeeded: y) &* 0xbf58476d1ce4e5b9 ^ UInt64(truncatingIfNeeded: z)
        value = (value ^ (value>>30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value>>27)) &* 0x94d049bb133111eb
        return value ^ (value>>31)
    }
}
