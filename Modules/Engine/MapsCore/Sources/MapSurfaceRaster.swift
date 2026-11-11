import Assets
import Formats
import Foundation
import Meshing
import Voxel
import WorldModel

package enum MapSurfaceRaster {
    private struct Color {
        let index: UInt32
        let pixel: SIMD4<UInt8>
        let tint: UInt32
        let kind: Int?
    }
    private struct Section {
        let page: SectionPage
        let colors: [Color]
        let air: [Bool]
        let solid: [Bool]
        let omitted: [Bool]
        let terrain: [Bool?]
    }

    package static func build(
        _ geometry: MapGeometry, columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary,
        check: @Sendable () throws -> Void, colors: [BlockState: UInt32] = [:]
    ) throws -> ProjectedMap {
        try check()
        var cache: [BlockState: Color] = [:]
        var biomeColors: [SIMD2<UInt32>: SIMD4<UInt8>] = [:]
        let measuresTerrain = geometry.mode == .surface && geometry.projection == .top
        let catalog = try measuresTerrain ? materials.blockCatalog.get() : nil
        let prepared = try columns.mapValues { column in
            try check()
            return try column.sections.keys.filter { sy in
                geometry.mode != .slice || sy == floorDiv(geometry.plane, 16)
            }.sorted(by: geometry.projection.reverseDepth ? (>) : (<)).map { sy in
                try check()
                let page = column.sections[sy]!
                let colors = page.palette.map { state in
                    if state.isAir || state.isOmitted { return Color(index: 0, pixel: .zero, tint: 0, kind: nil) }
                    if let ready = cache[state] { return ready }
                    let pixel: SIMD4<UInt8>
                    if let packed = colors[state] {
                        pixel = SIMD4(UInt8(packed & 255), UInt8(packed >> 8 & 255), UInt8(packed >> 16 & 255), 255)
                    } else {
                        pixel = materials.averageColor(for: state, face: geometry.projection.face)
                    }
                    let tint = materials.biomes == nil ? 0 : state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : materials.material(state).tint
                    let value = Color(index: UInt32(cache.count), pixel: pixel, tint: tint, kind: materials.biomes == nil ? nil : BiomeColors.kind(state))
                    cache[state] = value
                    return value
                }
                return Section(
                    page: page, colors: colors, air: page.palette.map(\.isAir),
                    solid: page.palette.map { !$0.isAir && !$0.isOmitted },
                    omitted: page.palette.map(\.isOmitted),
                    terrain: catalog.map { catalog in page.palette.map { BlockTraits.terrainSurface($0, catalog: catalog, guide: materials.guide) } } ?? [])
            }
        }
        var pixels = [UInt8](repeating: 0, count: geometry.width * geometry.height * 4)
        var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
        var known = Data(count: geometry.width * geometry.height)
        var terrainHeights = measuresTerrain ? [Int32](repeating: .min, count: geometry.width * geometry.height) : nil
        let reverse = geometry.projection.reverseDepth
        let plane = geometry.planeDepth
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                let point = geometry.position(x: x, y: y, depth: 0)
                guard let sections = prepared[point.column] else { continue }
                known[x + y * geometry.width] = 255
                let offset = (point.x & 15) + (point.z & 15) * 16
                if measuresTerrain {
                    terrain: for section in sections {
                        guard section.terrain.contains(true) || section.terrain.contains(nil) else { continue }
                        for ly in stride(from: 15, through: 0, by: -1) {
                            let wy = section.page.y * 16 + ly
                            guard wy >= geometry.low.y, wy <= geometry.high.y else { continue }
                            let id = Int(section.page.indices[offset + ly * 256])
                            guard let ground = section.terrain[id] else { break terrain }
                            if ground {
                                terrainHeights?[x + y * geometry.width] = Int32(wy)
                                break terrain
                            }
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
                    if !section.solid.contains(true), !section.omitted.contains(true) {
                        if section.air.contains(true) { foundAir = true }
                        cursor = upper
                        continue
                    }
                    for depth in lower..<upper {
                        let wy = reverse ? geometry.high.y - depth : geometry.low.y + depth
                        let id = Int(section.page.indices[offset + (wy & 15) * 256])
                        if section.omitted[id] { known[x + y * geometry.width] = 0 }
                        if section.air[id] {
                            foundAir = true
                            continue
                        }
                        guard section.solid[id], foundAir else { continue }
                        let state = section.page.palette[id]
                        let entry = section.colors[id]
                        var color = entry.pixel
                        if let biomes = materials.biomes {
                            let biome = columns[point.column]?.biomes?[section.page.y]?.name(point.x, wy, point.z) ?? "minecraft:plains"
                            let tint = entry.kind.map { biomes.tint(kind: $0, biome: biome, x: point.x, z: point.z, otherwise: entry.tint) } ?? entry.tint
                            let key = SIMD2(entry.index, tint)
                            if let cached = biomeColors[key] {
                                color = cached
                            } else {
                                color = materials.averageColor(for: state, face: geometry.projection.face, tint: tint)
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
        return ProjectedMap(pixels: Data(pixels), depths: depths, known: known, terrainHeights: terrainHeights)
    }
}
