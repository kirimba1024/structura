import Assets
import Foundation
import Voxel
import WorldModel

package enum BiomeBlend {
    package static let radius = 2

    package static func tint(
        _ state: BlockState, at point: BlockPosition, column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], colors: BiomeColors?, otherwise: UInt32,
        radius: Int = BiomeBlend.radius
    ) -> UInt32 {
        guard let kind = BiomeColors.kind(state) else { return otherwise }
        return tint(kind: kind, at: point, column: column, neighbors: neighbors, colors: colors, otherwise: otherwise, radius: radius)
    }

    package static func tint(
        kind: Int, at point: BlockPosition, column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], colors: BiomeColors?, otherwise: UInt32,
        radius: Int = BiomeBlend.radius
    ) -> UInt32 {
        guard let colors else { return otherwise }
        let name = column.biomes?[point.section]?.name(point.x, point.y, point.z) ?? "minecraft:plains"
        guard radius > 0 else { return colors.tint(kind: kind, biome: name, x: point.x, z: point.z, otherwise: otherwise) }
        var red = 0
        var green = 0
        var blue = 0
        var count = 0
        let minX = point.x - radius
        let maxX = point.x + radius
        let minZ = point.z - radius
        let maxZ = point.z + radius
        for qz in floorDiv(minZ, 4)...floorDiv(maxZ, 4) {
            for qx in floorDiv(minX, 4)...floorDiv(maxX, 4) {
                let x0 = max(minX, qx * 4)
                let x1 = min(maxX, qx * 4 + 3)
                let z0 = max(minZ, qz * 4)
                let z1 = min(maxZ, qz * 4 + 3)
                let p = BlockPosition(x: x0, y: point.y, z: z0)
                let source = p.column == column.address ? column : neighbors[p.column]
                let biome = source?.biomes?[p.section]?.name(p.x, p.y, p.z) ?? name
                let weight = (x1 - x0 + 1) * (z1 - z0 + 1)
                if kind == 0, colors.entries[biome]?.swamp == true {
                    for z in z0...z1 {
                        for x in x0...x1 {
                            let tint = BiomeColors.swampGrass(x: x, z: z)
                            red += Int(tint & 255)
                            green += Int(tint >> 8 & 255)
                            blue += Int(tint >> 16 & 255)
                        }
                    }
                } else {
                    let tint = colors.tint(kind: kind, biome: biome, x: x0, z: z0, otherwise: otherwise)
                    red += Int(tint & 255) * weight
                    green += Int(tint >> 8 & 255) * weight
                    blue += Int(tint >> 16 & 255) * weight
                }
                count += weight
            }
        }
        return 0xff00_0000 | UInt32(red / count) | UInt32(green / count) << 8 | UInt32(blue / count) << 16
    }
}
