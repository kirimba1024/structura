import Assets
import Foundation
import Voxel
import WorldModel

package struct FluidImmersion: Sendable {
    package let block: BlockPosition
    package let kind: Int
    package let surface: Double
    package let fog: SIMD4<Float>

    package func contains(_ position: SIMD3<Double>) -> Bool {
        kind != 0 && Int(floor(position.x)) == block.x && Int(floor(position.y)) == block.y && Int(floor(position.z)) == block.z
            && (kind == 2 ? position.y <= surface : position.y < surface)
    }

    package static func probes(_ camera: CameraSnapshot) -> [(position: SIMD3<Double>, kind: Int)] {
        let center = camera.position + SIMD3<Double>(camera.forward) * 0.05
        let height = camera.orthographicSpan.map { Double($0) / 2 } ?? 0.05 * Double(CameraSnapshot.tangent)
        let right = SIMD3<Double>(camera.right) * height * Double(camera.aspect)
        let up = SIMD3<Double>(camera.up) * height
        return [
            (camera.position, 1), (center, 2),
            (center - right - up, 2), (center - right + up, 2),
            (center + right - up, 2), (center + right + up, 2),
        ]
    }

    package static func sample(_ block: BlockPosition, column: ChunkColumn, colors: BiomeColors?) -> Self {
        let state = column.sections[block.section]?.state(block.x & 15, block.y & 15, block.z & 15) ?? BlockState.air
        let kind = FluidKind.of(state)
        let above = column.sections[floorDiv(block.y + 1, 16)]?.state(block.x & 15, (block.y + 1) & 15, block.z & 15) ?? BlockState.air
        let surface = Double(block.y) + Double(FluidKind.of(above) == kind && kind != 0 ? 1 : FluidSurface.levelHeight(state))
        let biome = column.biomes?[block.section]?.name(block.x, block.y, block.z) ?? "minecraft:plains"
        let packed = kind == 2 ? BiomeColors.packed(0x991a00) : colors?.entries[biome]?.waterFog ?? BiomeColors.packed(0x050533)
        let color = SIMD3(Float(packed & 255), Float(packed >> 8 & 255), Float(packed >> 16 & 255)) / 255
        return Self(block: block, kind: kind, surface: surface, fog: SIMD4(color, kind == 2 ? 1 / 5.0 : 1 / 60.0))
    }
    package init(block: BlockPosition, kind: Int, surface: Double, fog: SIMD4<Float>) {
        self.block = block
        self.kind = kind
        self.surface = surface
        self.fog = fog
    }
}
