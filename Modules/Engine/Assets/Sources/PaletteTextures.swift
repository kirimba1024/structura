import CoreGraphics
import Formats
import Foundation
import ImageIO
import WorldModel

package enum PaletteTextures {
    package static func images(
        _ archive: ZipArchive, blockFallbacks: [String: TexturePixels] = [:], byteBudget: Int = 64 << 20
    ) throws -> [(String, CGImage)] {
        var remaining = byteBudget
        let sources = try ["armor_trims", "blocks", "items"].flatMap { name -> [[String: Any]] in
            guard let bytes = try archive.read("assets/minecraft/atlases/" + name + ".json"),
                let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any], let sources = root["sources"] as? [[String: Any]]
            else { return [] }
            return sources
        }
        func image(_ id: String, palette: Bool = false) throws -> (Int, Int, [UInt8]) {
            let palettePath = FontRaster.resource(id + ".png", directory: "textures/palettes")
            let path = palette && archive.entries[palettePath] != nil ? palettePath : FontRaster.resource(id + ".png", directory: "textures")
            if let fallback = blockFallbacks[path] {
                guard remaining >= TexturePixels.byteCount else { throw WorldError.invalid("Palette textures exceed their memory budget") }
                return (TexturePixels.side, TexturePixels.side, fallback.rgba)
            }
            guard let data = try archive.read(path),
                let image = PixelImage.png(data, maximumWidth: 2048, maximumHeight: 2048, byteBudget: min(remaining, 16 << 20))
            else { throw WorldError.invalid("Invalid palette texture: " + id) }
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let valid = pixels.withUnsafeMutableBytes { data -> Bool in
                guard
                    let context = CGContext(
                        data: data.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard valid else { throw WorldError.invalid("Unable to decode palette texture") }
            return (image.width, image.height, pixels)
        }
        func color(_ pixels: [UInt8], _ i: Int) -> UInt32 { UInt32(pixels[i]) << 16 | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2]) }
        var result: [(String, CGImage)] = []
        for source in sources where (source["type"] as? String)?.hasSuffix("paletted_permutations") == true {
            guard let names = source["textures"] as? [String], let key = source["palette_key"] as? String,
                let variants = source["permutations"] as? [String: String]
            else { throw WorldError.invalid("Invalid palette permutations") }
            let (_, _, base) = try image(key, palette: true)
            for (suffix, palette) in variants.sorted(by: { $0.key < $1.key }) {
                let (_, _, replacement) = try image(palette, palette: true)
                guard replacement.count == base.count else { throw WorldError.invalid("Texture palettes have different sizes") }
                let mapping = Dictionary(
                    stride(from: 0, to: base.count, by: 4).filter { base[$0 + 3] > 0 }.map { (color(base, $0), $0) }, uniquingKeysWith: { _, last in last })
                for name in names {
                    try Task.checkCancellation()
                    let (width, height, original) = try image(name)
                    guard original.count <= remaining else { throw WorldError.invalid("Palette textures exceed their memory budget") }
                    remaining -= original.count
                    var pixels = original
                    for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 0 {
                        guard let j = mapping[color(original, i)] else { continue }
                        for channel in 0..<3 { pixels[i + channel] = replacement[j + channel] }
                        pixels[i + 3] = UInt8(Int(original[i + 3]) * Int(replacement[j + 3]) / 255)
                    }
                    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
                        let generated = CGImage(
                            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                            shouldInterpolate: false, intent: .defaultIntent)
                    else { throw WorldError.invalid("Unable to build palette texture") }
                    result.append((String(name.split(separator: ":").last ?? "") + "_" + suffix, generated))
                    guard result.count <= 4096 else { throw WorldError.invalid("Too many palette textures") }
                }
            }
        }
        return result
    }
}
