import Foundation
import Synchronization

struct MapTextureGrid: Sendable {
    let indices: [UInt16]
    let tiles: [RasterImage]
    var byteCount: Int { indices.count*2+tiles.reduce(0) { $0+$1.pixels.count } }
}

struct MapTileKey: Hashable,Sendable {
    let state: BlockState
    let biome: String
    var coveredFluid = false
    var object: BlockEntity? = nil

    static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.state == rhs.state && lhs.biome == rhs.biome && lhs.coveredFluid == rhs.coveredFluid && lhs.object == rhs.object
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(state); hasher.combine(biome); hasher.combine(coveredFluid)
        if let object { hasher.combine(object.position) }
    }
}

final class MapTileCache: Sendable {
    private struct Key: Hashable { let blocks: [MapTileKey]; let projection: MapProjection }
    private let images = Mutex<[Key: RasterImage]>([:])

    func tile(_ blocks: [MapTileKey],projection: MapProjection,materials: MaterialLibrary) throws -> RasterImage {
        let key = Key(blocks: blocks,projection: projection)
        if let image = images.withLock({ $0[key] }) { return image }
        var colors = [Float](repeating: 0,count: 1024)
        for block in blocks {
            let image: RasterImage
            if blocks.count > 1 { image = try tile([block],projection: projection,materials: materials) }
            else {
                var states = [block.state]
                if block.coveredFluid { states.append(BlockState(name: FluidSurface.kind(block.state) == 2 ? "minecraft:lava" : "minecraft:water",properties: [:])) }
                let value = BlockClipboard(dataVersion: 3955,size: SIMD3(1,states.count,1),palette: states,
                    indices: states.indices.map { UInt32($0) },objects: block.object.map { [$0] } ?? [])
                image = try OrthographicRaster.tile(SurfaceMesh.build(value,materials: materials,biome: block.biome),
                    materials: materials,projection: projection,side: 16)
            }
            for i in stride(from: 0,to: 1024,by: 4) {
                let alpha = Float(image.pixels[i+3])/255,remaining = 1-colors[i+3]
                for channel in 0..<3 { colors[i+channel] += Float(image.pixels[i+channel])*alpha*remaining }
                colors[i+3] += alpha*remaining
            }
        }
        var pixels = [UInt8](repeating: 0,count: 1024)
        for i in stride(from: 0,to: 1024,by: 4) where colors[i+3] > 0 {
            for channel in 0..<3 { pixels[i+channel] = UInt8(clamping: Int((colors[i+channel]/colors[i+3]).rounded())) }
            pixels[i+3] = UInt8(clamping: Int((colors[i+3]*255).rounded()))
        }
        let image = RasterImage(width: 16,height: 16,pixels: pixels)
        images.withLock {
            if $0.count >= 4096 { $0.removeAll(keepingCapacity: true) }
            $0[key] = image
        }
        return image
    }
}

struct MapTextureBuilder {
    let cache: MapTileCache
    let projection: MapProjection
    let materials: MaterialLibrary
    private var ids: [[MapTileKey]: UInt16] = [:]
    private(set) var tiles: [RasterImage] = []

    init(cache: MapTileCache,projection: MapProjection,materials: MaterialLibrary) {
        self.cache = cache; self.projection = projection; self.materials = materials
    }

    mutating func index(_ blocks: [MapTileKey]) throws -> UInt16 {
        guard !blocks.isEmpty else { return 0 }
        if let id = ids[blocks] { return id }
        guard tiles.count < 16384 else { return 0 }
        let image = try cache.tile(blocks,projection: projection,materials: materials)
        tiles.append(image)
        let id = UInt16(tiles.count)
        ids[blocks] = id
        return id
    }
}

extension MapTextureGrid {
    static func build(_ map: ProjectedMap,geometry: MapGeometry,columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary,
                      cache: MapTileCache,check: @Sendable () throws -> Void) throws -> Self? {
        guard geometry.step == 1,!materials.textures.isEmpty else { return nil }
        var indices = [UInt16](repeating: 0,count: map.depths.count)
        var builder = MapTextureBuilder(cache: cache,projection: geometry.projection,materials: materials)
        let objects = Dictionary(columns.values.flatMap(\.blockEntities).map { ($0.position,$0) },uniquingKeysWith: { first,_ in first })
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                let index = x+y*geometry.width,start = Int(map.depths[index])
                guard start >= 0 else { continue }
                var depth = start,blocks: [MapTileKey] = []
                while depth < geometry.depth {
                    let point = geometry.position(x: x,y: y,depth: depth)
                    guard let column = columns[point.column] else { break }
                    let page = column.sections[point.section]
                    let state = page?.state(point.x & 15,point.y & 15,point.z & 15) ?? BlockFill.air
                    if state.isOmitted { break }
                    if state.isAir {
                        let axis = geometry.projection.depthAxis,local = [point.x,point.y,point.z][axis] & 15
                        depth += page == nil || page?.palette.count == 1 ? (geometry.projection.reverseDepth ? local+1 : 16-local) : 1
                        continue
                    }
                    let above = BlockPosition(x: point.x,y: point.y+1,z: point.z)
                    let aboveState = column.sections[above.section]?.state(above.x & 15,above.y & 15,above.z & 15) ?? BlockFill.air
                    let covered = geometry.projection.depthAxis != 1 && FluidSurface.kind(state) > 0 && FluidSurface.kind(state) == FluidSurface.kind(aboveState)
                    let block = MapTileKey(state: state,biome: column.biomes?[point.section]?.name(point.x,point.y,point.z) ?? "minecraft:plains",
                        coveredFluid: covered,object: objects[point]?.moved(to: BlockPosition(x: 0,y: 0,z: 0)))
                    blocks.append(block)
                    if geometry.mode == .slice || materials.material(state).isOpaque || blocks.count == 8 { break }
                    depth += 1
                }
                indices[index] = try builder.index(blocks)
            }
        }
        return Self(indices: indices,tiles: builder.tiles)
    }
}
