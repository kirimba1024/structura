import CoreGraphics
import Formats
import Foundation
import ImageIO
import WorldModel

package struct BiomeColors: Sendable {
    package struct Colors: Sendable {
        package let grass: UInt32
        package let foliage: UInt32
        package let water: UInt32
        package var swamp = false
        package var waterFog: UInt32 = BiomeColors.packed(0x050533)
        package init(grass: UInt32, foliage: UInt32, water: UInt32, swamp: Bool = false, waterFog: UInt32 = BiomeColors.packed(0x050533)) {
            self.grass = grass
            self.foliage = foliage
            self.water = water
            self.swamp = swamp
            self.waterFog = waterFog
        }
    }
    package let entries: [String: Colors]
    private static let swampLow = packed(0x4c763c), swampHigh = packed(0x6a7039)
    private static let untintedLeaves: Set<String> = [
        "minecraft:spruce_leaves", "minecraft:birch_leaves", "minecraft:cherry_leaves", "minecraft:azalea_leaves", "minecraft:flowering_azalea_leaves",
    ]

    package static func packed(_ value: Int) -> UInt32 {
        MaterialLibrary.linearTint(0xff00_0000 | UInt32(value & 255) << 16 | UInt32(value & 0xff00) | UInt32(value >> 16 & 255))
    }

    package static func swampGrass(x: Int, z: Int) -> UInt32 {
        SimplexNoise.biomeInfo.value(Double(x) * 0.0225, Double(z) * 0.0225) < -0.1 ? swampLow : swampHigh
    }

    package static func colormap(_ name: String, archive: ZipArchive) throws -> [UInt8] {
        guard let bytes = try archive.read("assets/minecraft/textures/colormap/\(name).png"), let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == 256, image.height == 256
        else { throw WorldError.invalid("Invalid biome colormap") }
        var pixels = [UInt8](repeating: 0, count: 256 * 256 * 4)
        let ok = pixels.withUnsafeMutableBytes { data -> Bool in
            guard
                let context = CGContext(
                    data: data.baseAddress, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 256))
            return true
        }
        guard ok else { throw WorldError.invalid("Unable to decode biome colormap") }
        return pixels
    }

    package static func load(_ archive: ZipArchive) throws -> Self {
        let grass = try colormap("grass", archive: archive)
        let foliage = try colormap("foliage", archive: archive)
        func jsonColor(_ value: Any?) -> Int? {
            guard let color = AtmosphereResources.color(value) else { return nil }
            return Int((color.x * 255).rounded()) << 16 | Int((color.y * 255).rounded()) << 8 | Int((color.z * 255).rounded())
        }
        var entries: [String: Colors] = [:]
        let prefix = "data/minecraft/worldgen/biome/"
        for name in archive.entries.keys.sorted() where name.hasPrefix(prefix) && name.hasSuffix(".json") {
            guard let bytes = try archive.read(name), let fields = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                let temperature = fields["temperature"] as? Double, let effects = fields["effects"] as? [String: Any]
            else { continue }
            let rainfall = fields["downfall"] as? Double ?? 0.5
            let temp = max(0, min(1, temperature))
            let rain = max(0, min(1, rainfall)) * temp
            let x = Int((1 - temp) * 255)
            let y = Int((1 - rain) * 255)
            let index = (x + y * 256) * 4
            func color(_ data: [UInt8]) -> Int { Int(data[index]) << 16 | Int(data[index + 1]) << 8 | Int(data[index + 2]) }
            var g = jsonColor(effects["grass_color"]) ?? color(grass)
            let modifier = effects["grass_color_modifier"] as? String
            if modifier == "dark_forest" { g = ((g & 0xfefefe) + 0x28340a) >> 1 }
            if modifier == "swamp" { g = 0x6a7039 }
            entries["minecraft:" + String(name.dropFirst(prefix.count).dropLast(5))] = Colors(
                grass: packed(g), foliage: packed(jsonColor(effects["foliage_color"]) ?? color(foliage)),
                water: packed(jsonColor(effects["water_color"]) ?? 0x3f76e4), swamp: modifier == "swamp",
                waterFog: packed(jsonColor(effects["water_fog_color"]) ?? 0x050533))
        }
        return Self(entries: entries)
    }

    package static func kind(_ state: BlockState) -> Int? {
        switch state.name {
        case "minecraft:water", "minecraft:bubble_column", "minecraft:water_cauldron": return 2
        case "minecraft:grass_block", "minecraft:short_grass", "minecraft:tall_grass", "minecraft:fern", "minecraft:large_fern",
            "minecraft:potted_fern", "minecraft:sugar_cane", "minecraft:pink_petals":
            return 0
        case "minecraft:vine": return 1
        default: return state.name.hasSuffix("_leaves") && !untintedLeaves.contains(state.name) ? 1 : nil
        }
    }

    package func tint(_ state: BlockState, biome: String, x: Int, z: Int, otherwise: UInt32) -> UInt32 {
        guard let kind = Self.kind(state) else { return otherwise }
        return tint(kind: kind, biome: biome, x: x, z: z, otherwise: otherwise)
    }

    package func tint(kind: Int, biome: String, x: Int, z: Int, otherwise: UInt32) -> UInt32 {
        guard let colors = entries[biome] else { return otherwise }
        switch kind {
        case 0: return colors.swamp ? Self.swampGrass(x: x, z: z) : colors.grass
        case 1: return colors.foliage
        case 2: return colors.water
        default: return otherwise
        }
    }
    package init(entries: [String: Colors]) {
        self.entries = entries
    }
}
