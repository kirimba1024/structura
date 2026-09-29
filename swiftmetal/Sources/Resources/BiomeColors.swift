import Foundation
import CoreGraphics
import ImageIO

struct BiomeColors: Sendable {
    struct Colors: Sendable { let grass: UInt32; let foliage: UInt32; let water: UInt32 }
    let entries: [String: Colors]

    static func load(_ archive: ZipArchive) throws -> Self {
        func colormap(_ name: String) throws -> [UInt8] {
            guard let bytes = try archive.read("assets/minecraft/textures/colormap/\(name).png"),let source = CGImageSourceCreateWithData(bytes as CFData,nil),let image = CGImageSourceCreateImageAtIndex(source,0,nil),image.width == 256,image.height == 256 else { throw WorldError.invalid("Invalid biome colormap") }
            var pixels = [UInt8](repeating: 0,count: 256*256*4)
            let ok = pixels.withUnsafeMutableBytes { data -> Bool in
                guard let context = CGContext(data: data.baseAddress,width: 256,height: 256,bitsPerComponent: 8,bytesPerRow: 1024,space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image,in: CGRect(x: 0,y: 0,width: 256,height: 256)); return true
            }
            guard ok else { throw WorldError.invalid("Unable to decode biome colormap") }; return pixels
        }
        let grass = try colormap("grass"),foliage = try colormap("foliage")
        var entries: [String: Colors] = [:]
        let prefix = "data/minecraft/worldgen/biome/"
        func rgb(_ value: Int) -> UInt32 { MaterialLibrary.linearTint(0xff000000 | UInt32(value & 255)<<16 | UInt32(value & 0xff00) | UInt32(value >> 16 & 255)) }
        for name in archive.entries.keys.sorted() where name.hasPrefix(prefix) && name.hasSuffix(".json") {
            guard let bytes = try archive.read(name),let fields = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let temperature = fields["temperature"] as? Double,let rainfall = fields["downfall"] as? Double,let effects = fields["effects"] as? [String: Any] else { continue }
            let temp = max(0,min(1,temperature)),rain = max(0,min(1,rainfall))*temp
            let x = Int((1-temp)*255),y = Int((1-rain)*255),index = (x+y*256)*4
            func color(_ data: [UInt8]) -> Int { Int(data[index]) << 16 | Int(data[index+1]) << 8 | Int(data[index+2]) }
            var g = effects["grass_color"] as? Int ?? color(grass)
            if effects["grass_color_modifier"] as? String == "dark_forest" { g = ((g & 0xfefefe)+0x28340a) >> 1 }
            if effects["grass_color_modifier"] as? String == "swamp" { g = 0x6a7039 }
            entries["minecraft:"+String(name.dropFirst(prefix.count).dropLast(5))] = Colors(grass: rgb(g),foliage: rgb(effects["foliage_color"] as? Int ?? color(foliage)),water: rgb(effects["water_color"] as? Int ?? 0x3f76e4))
        }
        return Self(entries: entries)
    }

    static func kind(_ state: BlockState) -> Int? {
        if ["minecraft:water","minecraft:bubble_column"].contains(state.name) { return 2 }
        if ["minecraft:grass_block","minecraft:short_grass","minecraft:tall_grass","minecraft:fern","minecraft:large_fern","minecraft:potted_fern"].contains(state.name) { return 0 }
        if state.name.hasSuffix("_leaves"),!["minecraft:spruce_leaves","minecraft:birch_leaves","minecraft:cherry_leaves","minecraft:azalea_leaves","minecraft:flowering_azalea_leaves"].contains(state.name) || state.name == "minecraft:vine" { return 1 }
        return nil
    }

    func tint(_ state: BlockState,biome: String,otherwise: UInt32) -> UInt32 {
        guard let colors = entries[biome] else { return otherwise }
        switch Self.kind(state) {
        case 0: return colors.grass
        case 1: return colors.foliage
        case 2: return colors.water
        default: return otherwise
        }
    }
}
