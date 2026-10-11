import Voxel
import Assets
import WorldModel
import Foundation

package enum BiomeBlend {
    package static func tint(_ state: BlockState,at point: BlockPosition,column: ChunkColumn,neighbors: [ColumnAddress: ChunkColumn],colors: BiomeColors?,otherwise: UInt32,radius: Int = 2) -> UInt32 {
        guard let kind = BiomeColors.kind(state) else { return otherwise }
        return tint(kind: kind,at: point,column: column,neighbors: neighbors,colors: colors,otherwise: otherwise,radius: radius)
    }

    package static func tint(kind: Int,at point: BlockPosition,column: ChunkColumn,neighbors: [ColumnAddress: ChunkColumn],colors: BiomeColors?,otherwise: UInt32,radius: Int = 2) -> UInt32 {
        guard let colors else { return otherwise }
        let name = column.biomes?[point.section]?.name(point.x,point.y,point.z) ?? "minecraft:plains"
        guard radius > 0 else { return colors.tint(kind: kind,biome: name,x: point.x,z: point.z,otherwise: otherwise) }
        var red = 0,green = 0,blue = 0,count = 0
        for dz in -radius...radius { for dx in -radius...radius {
            let p = BlockPosition(x: point.x+dx,y: point.y,z: point.z+dz)
            let source = p.column == column.address ? column : neighbors[p.column]
            let biome = source?.biomes?[p.section]?.name(p.x,p.y,p.z) ?? name
            let tint = colors.tint(kind: kind,biome: biome,x: p.x,z: p.z,otherwise: otherwise)
            red += Int(tint & 255); green += Int(tint >> 8 & 255); blue += Int(tint >> 16 & 255); count += 1
        } }
        return 0xff000000 | UInt32(red/count) | UInt32(green/count)<<8 | UInt32(blue/count)<<16
    }
}
