import Assets
import WorldModel

package struct WeatherColumn: Codable, Equatable, Sendable {
    package let cell: UInt32
    package let height: Float
    package let temperature: Float
    package let altitudeNoise: Float
    package init(x: Int, z: Int, height: Float, temperature: Float, altitudeNoise: Float = 0) {
        cell = UInt32(x | z << 4)
        self.height = height
        self.temperature = temperature
        self.altitudeNoise = altitudeNoise
    }
    package var valid: Bool {
        cell < 256 && height.isFinite && abs(height) <= 2048 && temperature.isFinite && abs(temperature) <= 16 && altitudeNoise.isFinite
            && abs(altitudeNoise) <= 16
    }
}

package enum WeatherColumns {
    package static func build(_ column: ChunkColumn, materials: MaterialLibrary) -> [WeatherColumn] {
        build(column, materials: materials, check: {})
    }

    package static func build(_ column: ChunkColumn, materials: MaterialLibrary, check: @Sendable () throws -> Void) rethrows -> [WeatherColumn] {
        try check()
        guard let biomes = column.biomes, let lowestBiome = biomes.keys.min(), !materials.atmosphere.biomes.isEmpty else { return [] }
        let minimumY = column.minimumY ?? min(column.sections.keys.min() ?? lowestBiome, lowestBiome) * 16
        var heights = column.motionBlocking ?? [Int](repeating: Int.min, count: 256)
        if column.motionBlocking == nil {
            for y in column.sections.keys.sorted(by: >) {
                try check()
                let page = column.sections[y]!
                let blocking = try page.palette.enumerated().map { index, state in
                    if index & 63 == 0 { try check() }
                    let traits = BlockTraits(state, guide: materials.guide)
                    return state.isOmitted
                        || !state.isAir && !traits.crossPlant && !traits.crop && !(traits.foliage && !traits.leaves)
                            && ![
                                "minecraft:torch", "minecraft:wall_torch", "minecraft:soul_torch", "minecraft:soul_wall_torch", "minecraft:fire",
                                "minecraft:soul_fire", "minecraft:light",
                            ].contains(state.name)
                }
                for z in 0..<16 {
                    try check()
                    for x in 0..<16 where heights[x + z * 16] == Int.min {
                        for localY in stride(from: 15, through: 0, by: -1) where blocking[Int(page.indices[x + z * 16 + localY * 256])] {
                            let state = page.palette[Int(page.indices[x + z * 16 + localY * 256])]
                            heights[x + z * 16] = state.isOmitted ? Int.max : y * 16 + localY + 1
                            break
                        }
                    }
                }
            }
        }
        var result: [WeatherColumn] = []
        for z in 0..<16 {
            try check()
            for x in 0..<16 {
                let height = heights[x + z * 16]
                guard height != Int.max else { continue }
                let y = height == Int.min ? minimumY : height
                let section = floorDiv(y, 16)
                let name = (biomes[section] ?? biomes[biomes.keys.max() ?? section])?.name(x, y, z)
                guard let name, let biome = materials.atmosphere.biomes[name], biome.precipitation else { continue }
                let worldX = column.address.x * 16 + x
                let worldZ = column.address.z * 16 + z
                result.append(
                    WeatherColumn(
                        x: x, z: z, height: Float(y), temperature: biome.temperature(x: worldX, z: worldZ),
                        altitudeNoise: BiomeAtmosphere.altitudeNoise(x: worldX, z: worldZ)))
            }
        }
        return result
    }
}
