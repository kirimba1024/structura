import Assets
import Formats
import WorldModel

package enum WaterloggedDepthFixture {
    package static let point = BlockPosition(x: 8, y: 1, z: 8)

    package static func materials() throws -> MaterialLibrary {
        let native = try TestResources.java1211Materials()
        var textures = native.textures
        var stone = false
        var water = false
        for (index, tile) in textures.enumerated() {
            if tile.name == "stone" || tile.name.hasSuffix("/stone") {
                textures[index] = TexturePixels(name: tile.name, rgba: Array(repeating: [255, 0, 0, 255] as [UInt8], count: 256).flatMap { $0 })
                stone = true
            } else if ["water_still", "water_flow"].contains(tile.name) || tile.name.hasSuffix("/water_still") || tile.name.hasSuffix("/water_flow") {
                textures[index] = TexturePixels(name: tile.name, rgba: Array(repeating: [0, 0, 255, 128] as [UInt8], count: 256).flatMap { $0 })
                water = true
            }
        }
        guard stone && water else { throw WorldError.invalid("Native stone and water textures are required") }
        return MaterialLibrary(
            textures: textures, layers: native.layers, models: native.models, objects: native.objects, biomes: native.biomes, guide: native.guide,
            atmosphere: native.atmosphere, portals: native.portals, surfaceRules: native.surfaceRules, blockCatalog: native.blockCatalog)
    }

    package static func column(type: String, wet: Bool) throws -> ChunkColumn {
        let base = try BlockCatalog.resolve("stone_slab")
        var properties = base.properties
        properties["type"] = type
        properties["waterlogged"] = wet ? "true" : "false"
        let slab = BlockState(name: base.name, properties: properties)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        return ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, slab], indices: indices)], sourceBytes: 0, fingerprint: 0)
    }
}
