import Voxel
import Assets
import WorldModel
import Foundation

package enum MapSurfaceRaster {
    private struct ColorKey: Hashable { let state: BlockState; let tint: UInt32 }
    private struct Section {
        let page: SectionPage
        let colors: [SIMD4<UInt8>]
        let air: [Bool]
        let solid: [Bool]
        let omitted: [Bool]
        let terrain: [Bool?]
    }

    package static func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        check: @Sendable () throws -> Void, colors: [BlockState: UInt32] = [:]
    ) throws -> ProjectedMap {
        var cache: [BlockState: SIMD4<UInt8>] = [:]
        var biomeColors: [ColorKey: SIMD4<UInt8>] = [:]
        let measuresTerrain = geometry.mode == .surface && geometry.projection == .top
        let prepared = columns.mapValues { column in
            column.sections.keys.filter { sy in
                geometry.mode != .slice || sy == floorDiv(geometry.plane,16)
            }.sorted(by: geometry.projection.reverseDepth ? (>) : (<)).map { sy in
                let page = column.sections[sy]!
                let colors = page.palette.map { state in
                    if state.isAir || state.isOmitted { return SIMD4<UInt8>.zero }
                    if let packed = colors[state] {
                        return SIMD4(UInt8(packed & 255),UInt8(packed >> 8 & 255),UInt8(packed >> 16 & 255),255)
                    }
                    if let ready = cache[state] { return ready }
                    let value = materials.averageColor(for: state, face: geometry.projection.face)
                    cache[state] = value
                    return value
                }
                return Section(
                    page: page, colors: colors, air: page.palette.map(\.isAir),
                    solid: page.palette.map { !$0.isAir && !$0.isOmitted },
                    omitted: page.palette.map(\.isOmitted),
                    terrain: measuresTerrain ? page.palette.map { BlockTraits.terrainSurface($0,guide: materials.guide) } : [])
            }
        }
        var pixels = [UInt8](repeating: 0, count: geometry.width * geometry.height * 4)
        var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
        var known = Data(count: geometry.width * geometry.height)
        var terrainHeights = measuresTerrain ? [Int32](repeating: .min,count: geometry.width*geometry.height) : nil
        let reverse = geometry.projection.reverseDepth
        let plane = geometry.planeDepth
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                let point = geometry.position(x: x, y: y, depth: 0)
                guard let sections = prepared[point.column] else { continue }
                known[x+y*geometry.width] = 255
                let offset = (point.x & 15) + (point.z & 15) * 16
                if measuresTerrain {
                    terrain: for section in sections {
                        guard section.terrain.contains(true) || section.terrain.contains(nil) else { continue }
                        for ly in stride(from: 15,through: 0,by: -1) {
                            let wy = section.page.y*16+ly
                            guard wy >= geometry.low.y,wy <= geometry.high.y else { continue }
                            let id = Int(section.page.indices[offset+ly*256])
                            guard let ground = section.terrain[id] else { break terrain }
                            if ground { terrainHeights?[x+y*geometry.width] = Int32(wy); break terrain }
                        }
                    }
                }
                var cave = geometry.mode == .cave
                if geometry.mode == .auto {
                    cave = sections.contains { section in
                        (0..<16).contains { ly in
                            let wy = section.page.y * 16 + ly
                            let depth = reverse ? geometry.high.y - wy : wy - geometry.low.y
                            return depth >= 0 && depth < plane
                                && section.solid[Int(section.page.indices[offset + ly * 256])]
                        }
                    }
                }
                let range = geometry.depthRange(isCave: cave)
                guard !range.isEmpty else { continue }
                var foundAir = !cave
                var cursor = range.lowerBound
                search: for section in sections {
                    let first =
                        reverse ? geometry.high.y - (section.page.y * 16 + 15) : section.page.y * 16 - geometry.low.y
                    let lower = max(range.lowerBound, first)
                    let upper = min(range.upperBound, first + 16)
                    guard lower < upper else { continue }
                    if lower > cursor { foundAir = true }
                    if !section.solid.contains(true),!section.omitted.contains(true) {
                        if section.air.contains(true) { foundAir = true }
                        cursor = upper
                        continue
                    }
                    for depth in lower..<upper {
                        let wy = reverse ? geometry.high.y - depth : geometry.low.y + depth
                        let id = Int(section.page.indices[offset + (wy & 15) * 256])
                        if section.omitted[id] { known[x+y*geometry.width] = 0 }
                        if section.air[id] {
                            foundAir = true
                            continue
                        }
                        guard section.solid[id], foundAir else { continue }
                        let state = section.page.palette[id]
                        var color = section.colors[id]
                        if let biomes = materials.biomes {
                            let biome = columns[point.column]?.biomes?[section.page.y]?.name(point.x,wy,point.z) ?? "minecraft:plains"
                            let base = state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : materials.material(state).tint
                            let tint = biomes.tint(state,biome: biome,x: point.x,z: point.z,otherwise: base)
                            let key = ColorKey(state: state,tint: tint)
                            if let cached = biomeColors[key] { color = cached }
                            else {
                                color = materials.averageColor(for: state,face: geometry.projection.face,tint: tint)
                                biomeColors[key] = color
                            }
                        }
                        let pixel = x + y * geometry.width
                        pixels[pixel * 4] = color.x
                        pixels[pixel * 4 + 1] = color.y
                        pixels[pixel * 4 + 2] = color.z
                        pixels[pixel * 4 + 3] = 255
                        depths[pixel] = Int32(depth)
                        break search
                    }
                    cursor = upper
                }
            }
        }
        return ProjectedMap(pixels: Data(pixels), depths: depths, known: known,terrainHeights: terrainHeights)
    }
}
