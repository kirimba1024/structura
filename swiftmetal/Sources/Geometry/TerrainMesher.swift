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
    var level: Int = 0
    var byteCount: Int { (opaque.count + translucent.count) * MemoryLayout<TerrainQuad>.stride + objects.count*MemoryLayout<ObjectQuad>.stride }
}

enum TerrainMesher {
    static func build(_ column: ChunkColumn,neighbors: [ColumnAddress:ChunkColumn],materials: MaterialLibrary,level: Int = 0) -> TerrainPacket {
        var opaque: [TerrainQuad] = [], translucent: [TerrainQuad] = [], approximations = Set<String>()
        opaque.reserveCapacity(16384)
        var joins: [UInt32] = [0], fluids: [String:UInt32] = [:]
        let grassLayer = materials.layers["grass_block_top"]
        let fluidStates = [BlockState(name: "minecraft:water",properties: ["level":"0"]),BlockState(name: "minecraft:lava",properties: ["level":"0"])]
        let fluidMaterials = fluidStates.map { materials.material($0) }
        var blockStates = [BlockFill.air]
        var blocks = [RenderBlock.air], states: [BlockState:UInt32] = [:]
        var prepared: [ColumnAddress:[Int:[UInt32]]] = [:]
        let columns = [column]+neighbors.keys.sorted().compactMap { neighbors[$0] }
        for input in columns {
            var pages: [Int:[UInt32]] = [:]
            for (y,page) in input.sections.sorted(by: { $0.key < $1.key }) {
                pages[y] = page.palette.map { state in
                    let id: UInt32
                    if let ready = states[state] { id = ready }
                    else {
                        id = UInt32(blocks.count); states[state] = id
                        let block = RenderBlock(state: state,materials: materials)
                        blocks.append(block); blockStates.append(state)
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
        var coarse: [UInt32: UInt32] = [:]
        if level > 0 {
            for (state,id) in states.sorted(by: { $0.value < $1.value }) where !blocks[Int(id)].isAir && blocks[Int(id)].kind != 2 && FluidSurface.kind(state) == 0 {
                coarse[id] = UInt32(blocks.count)
                blocks.append(RenderBlock(state: state,materials: materials,cubic: true)); blockStates.append(state); joins.append(0)
            }
        }
        let coarseIDs = Set(coarse.values)
        let occludes = blocks.map { $0.occlusion.allSatisfy { $0 == .full } }
        let fluidKinds = blockStates.map(FluidSurface.kind),fluidHeights = blockStates.map(FluidSurface.levelHeight)
        let exact = column.sections.mapValues { page in
            let palette = prepared[column.address]![page.y]!
            return page.indices.map { palette[Int($0)] }
        }
        let cells = CubicLOD.reduce(exact,step: 1 << min(3,max(0,level)),blocks: blocks,coarse: coarse)
        let offsets = [-1,1,-324,324,-18,18]
        for sy in column.sections.keys.sorted() {
            let palette = prepared[column.address]![sy]!, sectionCells = cells[sy]!
            if palette.allSatisfy({ blocks[Int($0)].isAir }) { continue }
            var halo = [UInt32](repeating: 0,count: 18*18*18)
            for input in columns {
                let dx = (input.address.x-column.address.x)*16, dz = (input.address.z-column.address.z)*16
                let xRange = max(0,-1-dx)..<min(16,17-dx), zRange = max(0,-1-dz)..<min(16,17-dz)
                for sourceY in (sy-1)...(sy+1) {
                    guard let source = input.sections[sourceY] else { continue }
                    let dy = (sourceY-sy)*16, lookup = prepared[input.address]![sourceY]!
                    let reduced = input.address == column.address ? cells[sourceY] : nil
                    for y in max(0,-1-dy)..<min(16,17-dy) { for z in zRange { for x in xRange {
                        let index = x+z*16+y*256
                        halo[(x+dx+1)+(z+dz+1)*18+(y+dy+1)*324] = reduced?[index] ?? lookup[Int(source.indices[index])]
                    } } }
                }
            }
            if palette.allSatisfy({ blocks[Int($0)].contained && occludes[Int($0)] }) {
                var covered = true
                for a in 1...16 { for b in 1...16 {
                    for index in [a+b*18,a+b*18+17*324,a+b*324,a+17*18+b*324,a*18+b*324,17+a*18+b*324] {
                        if !occludes[Int(halo[index])] { covered = false; break }
                    }
                    if !covered { break }
                }; if !covered { break } }
                if covered { continue }
            }
            var tints: [String: UInt32] = [:]
            for index in 0..<4096 {
                let id = sectionCells[index], block = blocks[Int(id)]
                let fluid = fluidKinds[Int(id)]
                if block.isAir && fluid == 0 { continue }
                let x = index & 15, z = (index>>4)&15, y = sy*16+(index>>8)
                let center = x+1+(z+1)*18+((index>>8)+1)*324
                if block.contained && (0..<6).allSatisfy({ blocks[Int(halo[center+offsets[$0]])].occlusion[$0^1] == .full }) { continue }
                let point = BlockPosition(x: column.address.x*16+x,y: y,z: column.address.z*16+z)
                func tinted(_ color: UInt32,state: BlockState? = nil) -> UInt32 {
                    let state = state ?? blockStates[Int(id)]
                    guard materials.biomes != nil,BiomeColors.kind(state) != nil else { return color }
                    let key = "\(state.name):\(x):\(z):\((y & 15)/4):\(color)"
                    if let cached = tints[key] { return cached }
                    let value = BiomeBlend.tint(state,at: point,column: column,neighbors: neighbors,colors: materials.biomes,otherwise: color)
                    tints[key] = value; return value
                }
                let position = UInt32(x) | UInt32(y+2048)<<8 | UInt32(z)<<24
                func hidden(_ face: Int,_ coverage: FaceMask) -> Bool {
                    let otherID = halo[center+offsets[face]], other = blocks[Int(otherID)]
                    return other.occlusion[face^1].contains(coverage) ||
                        (block.kind == 2 && joins[Int(otherID)] == joins[Int(id)] && other.boundary[face^1].contains(coverage))
                }
                if fluid != 0 {
                    let fluidState = fluidStates[fluid-1]
                    let material = fluidMaterials[fluid-1],shape = FluidSurface.shape(at: center,kind: fluid,halo: halo,kinds: fluidKinds,heights: fluidHeights,solid: occludes)
                    let tint = tinted(material.tint,state: fluidState)
                    let pure = block.water || fluid == 2
                    for face in 0..<6 {
                        let neighbor = Int(halo[center+offsets[face]])
                        if fluidKinds[neighbor] == fluid || blocks[neighbor].occlusion[face^1] == .full { continue }
                        if !pure && block.occlusion[face] == .full { continue }
                        let quad = TerrainQuad(position: position,surface: UInt32(material.faces[face]) | UInt32(face)<<16 | (fluid == 1 ? 2<<19 : 0),tint: tint,shape: shape)
                        if fluid == 1 { translucent.append(quad) } else { opaque.append(quad) }
                    }
                    if pure { continue }
                }
                func ambient(_ face: Int) -> UInt32 {
                    level == 0 && block.kind != 2 ? AmbientOcclusion.packed(face: face,center: center,halo: halo,solid: occludes) : 0
                }
                if let material = block.fallback {
                    if material.isCross {
                        for face in 6...7 { for reverse in [UInt32(0),1<<22] {
                            opaque.append(TerrainQuad(position: position,surface: UInt32(material.faces[0]) | UInt32(face)<<16 | 3<<19 | reverse,tint: tinted(material.tint),shape: 0))
                        } }
                        continue
                    }
                    let shape: UInt32 = block.water && !blocks[Int(halo[center+324])].water ? 1 : 0
                    for face in 0..<6 where !hidden(face,.full) {
                        let tint = material.faces[face] == grassLayer ? MaterialLibrary.grassTint : material.tint
                        let quad = TerrainQuad(position: position,surface: UInt32(material.faces[face]) | UInt32(face)<<16 | block.kind<<19 | (coarseIDs.contains(id) ? 1<<21 : 0) | ambient(face),tint: material.faces[face] == grassLayer || blockStates[Int(id)].name != "minecraft:grass_block" ? tinted(tint) : tint,shape: shape)
                        if block.kind == 2 { translucent.append(quad) } else { opaque.append(quad) }
                    }
                } else {
                    let seed = seed(x: column.address.x*16+x,y: y,z: column.address.z*16+z)
                    for (part,group) in block.groups.enumerated() {
                        let model = group.choose(seed &+ UInt64(part) &* 0x9e3779b97f4a7c15)
                        for face in model.faces {
                            if let side = face.cull, hidden(side,face.coverage) { continue }
                            let lighting = face.coverage == .full && occludes[Int(id)] ? ambient(face.direction) : 0
                            let quad = TerrainQuad(position: position,surface: UInt32(face.texture) | UInt32(face.direction)<<16 | block.kind<<19 | lighting,
                                tint: face.tinted ? tinted(block.tint) : 0xffffffff,shape: face.shape)
                            if block.kind == 2 { translucent.append(quad) } else { opaque.append(quad) }
                        }
                    }
                }
            }
        }
        if column.lights != nil {
            func illuminate(_ quads: inout [TerrainQuad]) {
                let directions = [SIMD3(-1,0,0),SIMD3(1,0,0),SIMD3(0,-1,0),SIMD3(0,1,0),SIMD3(0,0,-1),SIMD3(0,0,1)]
                for i in quads.indices {
                    let q = quads[i],face = Int(q.surface >> 16 & 7),offset = face < 6 ? directions[face] : .zero
                    let p = BlockPosition(x: column.address.x*16+Int(q.position & 255)+offset.x,y: Int(q.position >> 8 & 65535)-2048+offset.y,z: column.address.z*16+Int(q.position >> 24)+offset.z)
                    let light = VoxelLighting.sample(p,column: column,neighbors: neighbors)
                    quads[i] = TerrainQuad(position: q.position,surface: q.surface,tint: q.tint & 0x00ffffff | UInt32(light)<<24,shape: q.shape)
                }
            }
            illuminate(&opaque); illuminate(&translucent)
        }
        let mergedOpaque = QuadMerge.merge(opaque),mergedTranslucent = QuadMerge.merge(translucent)
        var minimumY = Int.max, maximumY = Int.min
        for quads in [mergedOpaque,mergedTranslucent] { for quad in quads {
            let y = Int(quad.position >> 8 & 65535)-2048,face = quad.surface >> 16 & 7
            let height = quad.shape & 0x80000000 != 0 && (face < 2 || face > 3) ? Int(quad.shape >> 4 & 15)+1 : 1
            minimumY = min(minimumY,y); maximumY = max(maximumY,y+height)
        } }
        if minimumY == Int.max { minimumY = 0; maximumY = 1 }
        return TerrainPacket(address: column.address,opaque: mergedOpaque,translucent: mergedTranslucent,
            minimumY: minimumY,maximumY: maximumY,sourceFingerprint: column.fingerprint,approximateStates: approximations,level: level)
    }

    static func seed(x: Int,y: Int,z: Int) -> UInt64 {
        var value = UInt64(truncatingIfNeeded: x) &* 0x9e3779b97f4a7c15 ^ UInt64(truncatingIfNeeded: y) &* 0xbf58476d1ce4e5b9 ^ UInt64(truncatingIfNeeded: z)
        value = (value ^ (value>>30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value>>27)) &* 0x94d049bb133111eb
        return value ^ (value>>31)
    }
}
