import Foundation
import CryptoKit
import CoreGraphics
import ImageIO

struct TexturePixels: Sendable {
    let name: String
    let rgba: [UInt8]
}

struct BlockMaterial: Sendable {
    let faces: [UInt16]
    let tint: UInt32
    let kind: UInt32
    var isOpaque: Bool { kind == 0 }
    var isFluid: Bool { kind == 2 }
    var isCross: Bool { kind == 3 }
}

struct MaterialLibrary: Sendable {
    private static let plants: Set<String> = ["short_grass","tall_grass","fern","large_fern","seagrass","tall_seagrass","dead_bush","dandelion","poppy","blue_orchid","allium","azure_bluet","red_tulip","orange_tulip","white_tulip","pink_tulip","oxeye_daisy","cornflower","lily_of_the_valley","brown_mushroom","red_mushroom","sugar_cane","vine"]
    static let grassTint = linearTint(0xff43956a)
    let textures: [TexturePixels]
    let layers: [String: UInt16]
    let fingerprint: Data
    let models: BlockModels?
    let objects: ObjectModels?

    init(textures: [TexturePixels],layers: [String:UInt16],models: BlockModels? = nil,objects: ObjectModels? = nil) {
        self.textures = textures; self.layers = layers; self.models = models; self.objects = objects
        var hash = SHA256()
        for tile in textures {
            hash.update(data: Data((tile.name+"\0").utf8)); hash.update(data: Data(tile.rgba))
        }
        for name in layers.keys.sorted() { hash.update(data: Data("\(name):\(layers[name]!)\0".utf8)) }
        if let models { hash.update(data: models.fingerprint) }
        if let objects { hash.update(data: objects.fingerprint) }
        fingerprint = Data(hash.finalize())
    }

    static func load(from jar: URL) throws -> Self {
        let archive = try ZipArchive(url: jar)
        let prefix = "assets/minecraft/textures/block/"
        let names = archive.entries.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".png") }.sorted()
        var missing = [UInt8](repeating: 255, count: 16*16*4)
        for z in 0..<16 { for x in 0..<16 {
            let i = (x+16*z)*4
            missing[i+1] = 0
            if ((x/4)+(z/4)) % 2 == 0 { missing[i] = 0; missing[i+2] = 0 }
        } }
        var textures = [TexturePixels(name: "missing", rgba: missing)], layers: [String: UInt16] = [:]
        guard names.count < 2048 else { throw WorldError.invalid("Resource pack exceeds the initial texture-array capacity") }
        for name in names {
            guard let png = try archive.read(name), let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw WorldError.invalid("Invalid block texture: \(name)")
            }
            guard image.width > 0, image.height >= image.width, image.width <= 4096 else { throw WorldError.invalid("Invalid texture dimensions") }
            let tile = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.width))!
            var rgba = [UInt8](repeating: 0, count: 1024)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.interpolationQuality = .none
                context.draw(tile, in: CGRect(x: 0, y: 0, width: 16, height: 16))
                return true
            }
            guard ok else { throw WorldError.invalid("Unable to decode texture pixels") }
            for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i+3] > 0 && rgba[i+3] < 255 {
                for c in 0..<3 { rgba[i+c] = UInt8(min(255, Int(rgba[i+c])*255/Int(rgba[i+3]))) }
            }
            let key = String(name.dropFirst(prefix.count).dropLast(4))
            layers[key] = UInt16(textures.count)
            textures.append(TexturePixels(name: key, rgba: rgba))
        }
        let opaque = Set(textures.indices.filter { i in stride(from: 3,to: textures[i].rgba.count,by: 4).allSatisfy { textures[i].rgba[$0] == 255 } }.map(UInt16.init))
        let loader = BlockModelLoader(layers: layers,opaque: opaque) { try archive.read($0) }
        let models = try loader.load(states: archive.entries.keys.filter { $0.hasPrefix("assets/minecraft/blockstates/") && $0.hasSuffix(".json") })
        return try Self(textures: textures,layers: layers,models: models,objects: ObjectModels.load(archive))
    }

    func material(_ state: BlockState) -> BlockMaterial {
        let name = String(state.name.split(separator: ":").last ?? "")
        func layer(_ key: String) -> UInt16 { layers[key] ?? 0 }
        var side = name, top = name, bottom = name, tint: UInt32 = 0xffffffff, kind: UInt32 = 0
        if name == "snow_block" { side = "snow"; top = side; bottom = side }
        if name == "grass_block" { side = "grass_block_side"; top = "grass_block_top"; bottom = "dirt" }
        if name == "mycelium" || name == "podzol" { side = name+"_side"; top = name+"_top"; bottom = "dirt" }
        if name.hasSuffix("_log") || name.hasSuffix("_stem") { top = name+"_top"; bottom = top }
        if name.hasSuffix("_leaves") {
            kind = 1
            tint = name == "birch_leaves" ? 0xff5fa780 : name == "spruce_leaves" ? 0xff619980 : 0xff3b923e
            if name == "cherry_leaves" || name == "azalea_leaves" || name == "flowering_azalea_leaves" { tint = 0xffffffff }
        }
        if name == "water" || name == "bubble_column" { side = "water_still"; top = side; bottom = side; tint = 0xffe46e3f; kind = 2 }
        if name == "lava" { side = "lava_still"; top = side; bottom = side }
        if name.contains("glass") || name == "ice" { kind = 2 }

        if name == "redstone_wire" {
            let power = Float(min(15,max(0,Int(state.properties["power"] ?? "0") ?? 0)))/15
            let red = power*0.6+(power > 0 ? 0.4 : 0.3), green = max(0,power*power*0.7-0.5)
            tint = 0xff000000 | UInt32((red*255).rounded()) | UInt32((green*255).rounded())<<8
        }
        if name == "melon_stem" || name == "pumpkin_stem" {
            let age = UInt32(min(7,max(0,Int(state.properties["age"] ?? "0") ?? 0)))
            tint = 0xff000000 | age*32 | (255-age*8)<<8 | age*4<<16
        }
        if name == "attached_melon_stem" || name == "attached_pumpkin_stem" { tint = 0xff00c7e0 }
        if name == "lily_pad" { tint = 0xff308020 }
        if name == "water_cauldron" { tint = 0xffe46e3f }

        if Self.plants.contains(name) {
            kind = 3
            if name.contains("grass") || name.contains("fern") || name == "vine" { tint = 0xff429c61 }
            if state.properties["half"] == "upper", layers[name+"_top"] != nil { side = name+"_top" }
            else if layers[name+"_bottom"] != nil { side = name+"_bottom" }
            top = side; bottom = side
        }
        if layers[side] == nil {
            let stem = name.replacingOccurrences(of: "_stairs", with: "").replacingOccurrences(of: "_slab", with: "").replacingOccurrences(of: "_wall", with: "")
            for candidate in [stem, stem+"s", stem+"_planks", name+"_side", name+"_top"] where layers[candidate] != nil {
                side = candidate; top = candidate; bottom = candidate; break
            }
        }
        return BlockMaterial(faces: [layer(side),layer(side),layer(bottom),layer(top),layer(side),layer(side)], tint: Self.linearTint(tint), kind: kind)
    }

    static func linearTint(_ color: UInt32) -> UInt32 {
        var result: UInt32 = 0xff000000
        for shift in [0,8,16] {
            let channel = Double((color >> shift) & 255)/255
            let linear = channel <= 0.04045 ? channel/12.92 : pow((channel+0.055)/1.055,2.4)
            result |= UInt32((linear*255).rounded()) << shift
        }
        return result
    }

}
