import Foundation
import Voxel
import WorldModel

package final class MapTexturePalette {
    package let page: SectionPage
    private let biomes: BiomePage?
    private var ids: [UInt16]

    package init(page: SectionPage, biomes: BiomePage?) {
        self.page = page
        self.biomes = biomes
        ids = [UInt16](repeating: 0, count: page.palette.count * max(1, biomes?.palette.count ?? 0) * 2)
    }

    package func index(at point: BlockPosition, coveredFluid: Bool = false, builder: inout MapTextureBuilder) throws -> UInt16? {
        let state = Int(page.indices[point.index])
        guard !page.palette[state].isAir, !page.palette[state].isOmitted else { return nil }
        let biome = biomes.map { Int($0.indices[(point.x & 15) / 4 + (point.z & 15) / 4 * 4 + (point.y & 15) / 4 * 16]) } ?? 0
        let key = state + (biome * 2 + (coveredFluid ? 1 : 0)) * page.palette.count
        if ids[key] != 0 { return ids[key] }
        let id = try builder.index([MapTileKey(state: page.palette[state], biome: biomes?.palette[biome] ?? "minecraft:plains", coveredFluid: coveredFluid)])
        ids[key] = id
        return id
    }
}
