import Assets
import Foundation
import Meshing
import WorldModel

package struct MapOverviewColumn: Codable, Sendable {
    package static let step = 4
    package let address: ColumnAddress
    package let sections: [Int: [UInt32]]
    package var surface: [UInt32]?
    package var heights: [Int32]?
    package var terrainHeights: [Int32]?
    package var samples: MapSurfaceSamples?
    package var known: Data?

    package var byteCount: Int { 2048 + (terrainHeights?.count ?? 0) * 4 + (samples?.byteCount ?? 0) + (known?.count ?? 0) + sections.count * 256 }

    package init(
        address: ColumnAddress, sections: [Int: [UInt32]], surface: [UInt32]? = nil, heights: [Int32]? = nil, terrainHeights: [Int32]? = nil,
        samples: [MapSurfaceSample]? = nil, known: Data? = nil
    ) {
        self.address = address
        self.sections = sections
        self.surface = surface
        self.heights = heights
        self.terrainHeights = terrainHeights
        self.samples = samples.map(MapSurfaceSamples.init)
        self.known = known
    }

    package static func build(_ column: ChunkColumn, materials: MaterialLibrary, colors cache: inout [BlockState: UInt32], includeVolume: Bool = true) throws
        -> Self
    {
        _ = try materials.blockCatalog.get()
        for page in column.sections.values {
            for state in page.palette where !state.isAir && !state.isOmitted && cache[state] == nil {
                let color = materials.averageColor(for: state)
                cache[state] = UInt32(color.x) | UInt32(color.y) << 8 | UInt32(color.z) << 16 | 0xff00_0000
            }
        }
        var sections: [Int: [UInt32]] = [:]
        for (sy, page) in column.sections where includeVolume {
            let colors: [UInt32] = page.palette.map { state in
                guard !state.isAir, !state.isOmitted else { return 0 }
                return cache[state]!
            }
            guard colors.contains(where: { $0 != 0 }) else { continue }
            var cells = [UInt32](repeating: 0, count: 64)
            for y in 0..<4 {
                for z in 0..<4 {
                    for x in 0..<4 {
                        search: for dy in stride(from: 3, through: 0, by: -1) {
                            for dz in 0..<4 {
                                for dx in 0..<4 {
                                    let index = x * 4 + dx + (z * 4 + dz) * 16 + (y * 4 + dy) * 256
                                    let color = colors[Int(page.indices[index])]
                                    if color != 0 {
                                        cells[x + z * 4 + y * 16] = color
                                        break search
                                    }
                                }
                            }
                        }
                    }
                }
            }
            sections[sy] = cells
        }
        let minimum = (column.sections.keys.min() ?? 0) * 16
        let maximum = (column.sections.keys.max() ?? 0) * 16 + 15
        let geometry = MapGeometry(
            bounds: BlockSelection(
                BlockPosition(x: column.address.x * 16, y: minimum, z: column.address.z * 16),
                BlockPosition(x: column.address.x * 16 + 15, y: maximum, z: column.address.z * 16 + 15)), projection: .top, mode: .surface, plane: 0)
        let raster = try MapSurfaceRaster.build(geometry, columns: [column.address: column], materials: materials, check: {}, colors: cache)
        var surface = raster.pixels.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        var heights = raster.depths.map { $0 < 0 ? Int32.min : Int32(maximum) - $0 }
        if let known = raster.known {
            for index in known.indices where known[index] == 0 {
                surface[index] = 0
                heights[index] = Int32.min
            }
        }
        var occludes: [BlockState: Bool] = [:]
        let samples = heights.enumerated().map { index, height -> MapSurfaceSample in
            guard height != Int32.min else { return MapSurfaceSample(states: [], biome: "minecraft:plains") }
            let x = column.address.x * 16 + (index & 15)
            let z = column.address.z * 16 + (index / 16)
            let biome = column.biomes?[floorDiv(Int(height), 16)]?.name(x, Int(height), z) ?? "minecraft:plains"
            var states: [BlockState] = []
            for y in stride(from: Int(height), through: minimum, by: -1) {
                let state = column.sections[floorDiv(y, 16)]?.state(x & 15, y & 15, z & 15) ?? BlockState.air
                if state.isAir { continue }
                if state.isOmitted { break }
                states.append(state)
                if occludes[state] == nil {
                    occludes[state] = RenderBlock(state: state, materials: materials).occlusion[OrthographicProjection.top.face] == .full
                }
                if occludes[state] == true { break }
            }
            return MapSurfaceSample(states: states, biome: biome)
        }
        return Self(
            address: column.address, sections: sections, surface: surface, heights: heights, terrainHeights: raster.terrainHeights, samples: samples,
            known: raster.known)
    }
}

package struct MapSurfaceSample: Codable, Hashable, Sendable {
    package let states: [BlockState]
    package let biome: String
    package init(states: [BlockState], biome: String) {
        self.states = states
        self.biome = biome
    }
}
