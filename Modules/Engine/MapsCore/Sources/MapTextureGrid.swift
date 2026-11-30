import Assets
import Foundation
import Meshing
import Voxel
import WorldModel

package struct MapTextureGrid: Sendable {
    package let indices: [UInt16]
    package let tiles: [RasterImage]
    package var ends: [Int32]? = nil
    package var reusedPixels = 0
    package var byteCount: Int { indices.count * 2 + (ends?.count ?? 0) * 4 + tiles.reduce(0) { $0 + $1.pixels.count } }
    package init(indices: [UInt16], tiles: [RasterImage], ends: [Int32]? = nil, reusedPixels: Int = 0) {
        self.indices = indices
        self.tiles = tiles
        self.ends = ends
        self.reusedPixels = reusedPixels
    }

    func covers(_ cell: Int, at fraction: SIMD2<Double>, pixelsPerCell: Double) -> Bool? {
        guard indices.indices.contains(cell), indices[cell] > 0 else { return nil }
        let index = Int(indices[cell]) - 1
        guard tiles.indices.contains(index) else { return false }
        let tile = tiles[index]
        guard tile.width == 16, tile.height == 16, tile.pixels.count == 1024 else { return false }
        let level = Int(min(4, max(0, log2(16 / pixelsPerCell))).rounded())
        let width = 16 >> level
        let x = Int(fraction.x * Double(width))
        let y = Int(fraction.y * Double(width))
        return Self.alpha(tile.pixels, x: x, y: y, level: level) > 0
    }

    private static func alpha(_ pixels: [UInt8], x: Int, y: Int, level: Int) -> Int {
        guard level > 0 else { return Int(pixels[(x + y * 16) * 4 + 3]) }
        let x = x * 2
        let y = y * 2
        let next = level - 1
        let sum =
            alpha(pixels, x: x, y: y, level: next) + alpha(pixels, x: x + 1, y: y, level: next)
            + alpha(pixels, x: x, y: y + 1, level: next) + alpha(pixels, x: x + 1, y: y + 1, level: next)
        return Int((Double(sum) / 4).rounded(.toNearestOrEven))
    }
}

package struct MapTileKey: Hashable, Sendable {
    package let state: BlockState
    package var biome: String
    package var coveredFluid = false
    package let object: BlockEntity?
    private let objectHash: Int?

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.state == rhs.state && lhs.biome == rhs.biome && lhs.coveredFluid == rhs.coveredFluid && lhs.objectHash == rhs.objectHash && lhs.object == rhs.object
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(state)
        hasher.combine(biome)
        hasher.combine(coveredFluid)
        if let object {
            hasher.combine(object.position)
            hasher.combine(objectHash)
        }
    }
    package init(state: BlockState, biome: String, coveredFluid: Bool = false, object: BlockEntity? = nil) {
        self.state = state
        self.biome = biome
        self.coveredFluid = coveredFluid
        self.object = object
        objectHash = object?.data.hashValue
    }
}

extension MapTextureGrid {
    package static func build(
        _ map: ProjectedMap, geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        cache: MapTileCache, seed: (geometry: MapGeometry, map: ProjectedMap, grid: MapTextureGrid)? = nil,
        knownPixelsOnly: Bool = false,
        check: @Sendable () throws -> Void
    ) throws -> Self? {
        guard geometry.step == 1, !materials.textures.isEmpty else { return nil }
        var indices = [UInt16](repeating: 0, count: map.depths.count)
        var ends: [Int32]? =
            geometry.startsAtPlane && geometry.mode == .projection && geometry.projection.depthAxis != 1
            ? [Int32](repeating: -1, count: map.depths.count) : nil
        var reusedPixels = 0
        var reused = [UInt16](repeating: 0, count: (seed?.grid.tiles.count ?? 0) + 1)
        let shift = seed.map { geometry.coordinate($0.geometry.position(x: 0, y: 0, depth: 0)).z } ?? 0
        var builder = MapTextureBuilder(cache: cache, projection: geometry.projection, materials: materials)
        let objects = Dictionary(columns.values.flatMap(\.blockEntities).map { ($0.position, $0) }, uniquingKeysWith: { first, _ in first })
        var palettes: [ColumnAddress: [Int: MapTexturePalette]] = [:]
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                let index = x + y * geometry.width
                let start = Int(map.depths[index])
                guard start >= 0, map.known?[index] != 0 else { continue }
                if let seed, let oldEnds = seed.grid.ends, oldEnds[index] >= 0, !knownPixelsOnly || seed.map.known?[index] != 0,
                    start == Int(seed.map.depths[index]) + shift, Int(oldEnds[index]) + shift < geometry.depth
                {
                    let oldID = Int(seed.grid.indices[index])
                    if oldID > 0 {
                        if reused[oldID] == 0 { reused[oldID] = builder.index(seed.grid.tiles[oldID - 1]) }
                        indices[index] = reused[oldID]
                        ends?[index] = Int32(Int(oldEnds[index]) + shift)
                        reusedPixels += 1
                        continue
                    }
                }
                let first = geometry.position(x: x, y: y, depth: start)
                if objects[first] == nil, let column = columns[first.column], let page = column.sections[first.section],
                    FluidKind.of(page.state(first.x & 15, first.y & 15, first.z & 15)) == 0
                {
                    let palette: MapTexturePalette
                    if let cached = palettes[first.column]?[first.section] {
                        palette = cached
                    } else {
                        palette = MapTexturePalette(page: page, biomes: column.biomes?[first.section])
                        palettes[first.column, default: [:]][first.section] = palette
                    }
                    if let id = try palette.index(at: first, builder: &builder), geometry.mode == .slice || builder.coversCell(id) {
                        indices[index] = id
                        ends?[index] = Int32(start)
                        continue
                    }
                }
                var depth = start
                var layers = MapTextureLayers()
                while depth < geometry.depth {
                    let point = geometry.position(x: x, y: y, depth: depth)
                    guard let column = columns[point.column] else { break }
                    let page = column.sections[point.section]
                    let state = page?.state(point.x & 15, point.y & 15, point.z & 15) ?? BlockState.air
                    if state.isOmitted { break }
                    if state.isAir {
                        let axis = geometry.projection.depthAxis
                        let local = [point.x, point.y, point.z][axis] & 15
                        depth += page == nil || page?.palette.count == 1 ? (geometry.projection.reverseDepth ? local + 1 : 16 - local) : 1
                        continue
                    }
                    let above = BlockPosition(x: point.x, y: point.y + 1, z: point.z)
                    let aboveState = column.sections[above.section]?.state(above.x & 15, above.y & 15, above.z & 15) ?? BlockState.air
                    let covered = geometry.projection.depthAxis != 1 && FluidKind.of(state) > 0 && FluidKind.of(state) == FluidKind.of(aboveState)
                    let id: UInt16
                    if objects[point] == nil, let page {
                        let palette: MapTexturePalette
                        if let cached = palettes[point.column]?[point.section] {
                            palette = cached
                        } else {
                            palette = MapTexturePalette(page: page, biomes: column.biomes?[point.section])
                            palettes[point.column, default: [:]][point.section] = palette
                        }
                        id = try palette.index(at: point, coveredFluid: covered, builder: &builder) ?? 0
                    } else {
                        let block = MapTileKey(
                            state: state, biome: column.biomes?[point.section]?.name(point.x, point.y, point.z) ?? "minecraft:plains",
                            coveredFluid: covered, object: objects[point]?.moved(to: BlockPosition.zero))
                        id = try builder.index([block])
                    }
                    let complete = layers.append(id, builder: builder)
                    if geometry.mode == .slice || complete {
                        ends?[index] = Int32(depth)
                        break
                    }
                    depth += 1
                }
                indices[index] = try builder.composite(layers.indices)
            }
        }
        return Self(indices: indices, tiles: builder.tiles, ends: ends, reusedPixels: reusedPixels)
    }
}
