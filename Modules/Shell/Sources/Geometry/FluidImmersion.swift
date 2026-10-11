import WorldModel
import Foundation

struct FluidImmersion: Sendable {
    let block: BlockPosition
    let kind: Int
    let surface: Double
    let fog: SIMD4<Float>

    func contains(_ position: SIMD3<Double>) -> Bool {
        kind != 0 && Int(floor(position.x)) == block.x && Int(floor(position.y)) == block.y && Int(floor(position.z)) == block.z && position.y < surface
    }

    static func sample(_ block: BlockPosition,column: ChunkColumn,colors: BiomeColors?) -> Self {
        let state = column.sections[block.section]?.state(block.x & 15,block.y & 15,block.z & 15) ?? BlockState.air
        let kind = FluidKind.of(state)
        let above = column.sections[floorDiv(block.y+1,16)]?.state(block.x & 15,(block.y+1) & 15,block.z & 15) ?? BlockState.air
        let surface = Double(block.y)+Double(FluidKind.of(above) == kind && kind != 0 ? 1 : FluidSurface.levelHeight(state))
        let biome = column.biomes?[block.section]?.name(block.x,block.y,block.z) ?? "minecraft:plains"
        let packed = kind == 2 ? BiomeColors.packed(0x991a00) : colors?.entries[biome]?.waterFog ?? BiomeColors.packed(0x050533)
        let color = SIMD3(Float(packed & 255),Float(packed >> 8 & 255),Float(packed >> 16 & 255))/255
        return Self(block: block,kind: kind,surface: surface,fog: SIMD4(color,kind == 2 ? 1/2.0 : 1/60.0))
    }
}
