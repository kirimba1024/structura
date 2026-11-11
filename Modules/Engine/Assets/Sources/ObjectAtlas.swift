import Concurrency
import CoreGraphics
import Formats
import Foundation
import ImageIO
import WorldModel

package struct AtlasTile: Sendable {
    package let origin: SIMD2<Float>
    package let size: SIMD2<Float>
    package init(origin: SIMD2<Float>, size: SIMD2<Float>) {
        self.origin = origin
        self.size = size
    }
}

package struct ObjectAtlas: Sendable {
    package static let placeholderTexture = "structura/missing_model"
    package let width: Int
    package let height: Int
    package let pixels: [UInt8]
    package let tiles: [String: AtlasTile]

    package func icon(_ texture: String) -> ObjectIcon? {
        guard let tile = tiles[texture], pixels.count == width * height * 4,
            [tile.origin.x, tile.origin.y, tile.size.x, tile.size.y].allSatisfy({ $0.isFinite && $0.rounded() == $0 }),
            tile.origin.x >= 0, tile.origin.y >= 0, tile.size.x > 0, tile.size.y > 0, tile.size.x <= 256, tile.size.y <= 256,
            tile.origin.x + tile.size.x <= Float(width), tile.origin.y + tile.size.y <= Float(height)
        else { return nil }
        let w = Int(tile.size.x)
        let h = Int(tile.size.y)
        var result = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let start = (Int(tile.origin.x) + (Int(tile.origin.y) + y) * width) * 4
            result.replaceSubrange(y * w * 4..<(y + 1) * w * 4, with: pixels[start..<start + w * 4])
        }
        return ObjectIcon(width: w, height: h, pixels: result, outlined: false)
    }

    package func validate() throws {
        guard (1...2048).contains(width), (1...16384).contains(height), pixels.count == width * height * 4 else {
            throw WorldError.invalid("Invalid object atlas dimensions")
        }
        for tile in tiles.values {
            let values = [tile.origin.x, tile.origin.y, tile.size.x, tile.size.y]
            guard values.allSatisfy({ $0.isFinite && $0.rounded() == $0 }),
                tile.origin.x >= 0, tile.origin.y >= 0, tile.size.x > 0, tile.size.y > 0,
                tile.origin.x + tile.size.x <= Float(width), tile.origin.y + tile.size.y <= Float(height)
            else {
                throw WorldError.invalid("Invalid object atlas tile")
            }
        }
    }

    package func uv(_ point: SIMD2<Float>, texture: String, normalized: Bool = false) -> SIMD2<Float> {
        guard let tile = tiles[texture] else { return .zero }
        return (tile.origin + (normalized ? point * tile.size : point)) / SIMD2(Float(width), Float(height))
    }

    package static func load(
        _ archive: ZipArchive, additionalTextures: [TexturePixels] = [], blockFallbacks: [String: TexturePixels] = [:],
        sourceByteBudget: Int = 64 << 20, progress: @Sendable (LoadingStep) throws -> Void = { _ in }
    )
        throws -> Self
    {
        guard (0...(64 << 20)).contains(sourceByteBudget) else { throw WorldError.invalid("Invalid object source texture budget") }
        struct Image {
            let name: String
            let image: CGImage
        }
        let names = archive.entries.keys.filter { name in
            let parts = name.split(separator: "/")
            guard parts.count >= 5, parts[0] == "assets", parts[2] == "textures", name.hasSuffix(".png") else { return false }
            let key = parts.dropFirst(3).joined(separator: "/")
            return ["entity/", "painting/", "item/", "block/", "font/", "models/armor/", "mob_effect/", "gui/sprites/mob_effect/"].contains {
                key.hasPrefix($0)
            }
        }
        var images: [Image] = []
        var remaining = sourceByteBudget
        for (index, name) in names.enumerated() {
            try progress(LoadingStep(title: "Object textures", completed: index, total: names.count))
            let image: CGImage
            if let fallback = blockFallbacks[name] {
                guard remaining >= TexturePixels.byteCount,
                    let replacement = PixelImage.rgba(Data(fallback.rgba), width: TexturePixels.side, height: TexturePixels.side)
                else { throw WorldError.invalid("Object source textures exceed their memory budget: " + name) }
                image = replacement
            } else {
                guard let data = try archive.read(name),
                    let decoded = PixelImage.png(data, maximumWidth: 4096, maximumHeight: 4096, byteBudget: remaining)
                else { throw WorldError.invalid("Invalid object texture or source pixel budget exceeded: " + name) }
                image = decoded
            }
            remaining -= max(image.bytesPerRow, image.width * 4) * image.height
            let parts = name.split(separator: "/")
            let path = String(parts.dropFirst(3).joined(separator: "/").dropLast(4))
            let key = parts[1] == "minecraft" ? path : String(parts[1]) + ":" + path
            let animated: Bool
            if blockFallbacks[name] == nil { animated = try archive.read(name + ".mcmeta") != nil } else { animated = false }
            let frame: CGImage
            if animated && image.height > image.width {
                guard let cropped = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.width)) else {
                    throw WorldError.invalid("Invalid object animation frame: \(name)")
                }
                frame = cropped
            } else {
                frame = image
            }
            images.append(Image(name: key, image: frame))
        }
        try progress(LoadingStep(title: "Object textures", completed: names.count, total: names.count))
        try progress(LoadingStep(title: "Texture palettes"))
        let palettes = try PaletteTextures.images(archive, blockFallbacks: blockFallbacks, byteBudget: remaining)
        remaining -= palettes.reduce(0) { $0 + $1.1.width * $1.1.height * 4 }
        images += palettes.map { Image(name: $0.0, image: $0.1) }
        for texture in additionalTextures {
            guard remaining >= TexturePixels.byteCount else { throw WorldError.invalid("Object source textures exceed their memory budget") }
            guard let image = PixelImage.rgba(Data(texture.rgba), width: TexturePixels.side, height: TexturePixels.side) else {
                throw WorldError.invalid("Invalid additional object texture: " + texture.name)
            }
            images.append(Image(name: "block/" + texture.name, image: image))
            remaining -= TexturePixels.byteCount
        }
        guard Set(images.map(\.name)).count == images.count else { throw WorldError.invalid("Duplicate object atlas texture name") }
        images.sort { $0.image.height == $1.image.height ? $0.name < $1.name : $0.image.height > $1.image.height }
        let width = 2048
        var x = 1
        var y = 1
        var row = 0
        var tiles: [String: AtlasTile] = [:]
        for item in images {
            guard item.image.width + 2 <= width else { throw WorldError.invalid("Object texture exceeds atlas width") }
            if x + item.image.width + 1 > width {
                x = 1
                y += row + 2
                row = 0
            }
            tiles[item.name] = AtlasTile(origin: SIMD2(Float(x), Float(y)), size: SIMD2(Float(item.image.width), Float(item.image.height)))
            x += item.image.width + 2
            row = max(row, item.image.height)
        }
        if x + 2 > width {
            x = 1
            y += row + 2
            row = 0
        }
        tiles[Self.placeholderTexture] = AtlasTile(origin: SIMD2(Float(x), Float(y)), size: SIMD2(repeating: 1))
        row = max(row, 1)
        var height = 1
        while height < y + row + 1 { height *= 2 }
        guard height <= 8192 else { throw WorldError.invalid("Object atlas exceeds its memory budget") }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for (index, item) in images.enumerated() {
            try progress(LoadingStep(title: "Texture atlas", completed: index, total: images.count))
            let w = item.image.width
            let h = item.image.height
            let tile = tiles[item.name]!
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let ok = rgba.withUnsafeMutableBytes { bytes -> Bool in
                guard
                    let context = CGContext(
                        data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(item.image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { throw WorldError.invalid("Unable to decode object texture") }
            for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] > 0 && rgba[i + 3] < 255 {
                for c in 0..<3 { rgba[i + c] = UInt8(min(255, Int(rgba[i + c]) * 255 / Int(rgba[i + 3]))) }
            }
            for dy in -1...h {
                for dx in -1...w {
                    let source = (min(h - 1, max(0, dy)) * w + min(w - 1, max(0, dx))) * 4
                    let target = ((Int(tile.origin.y) + dy) * width + Int(tile.origin.x) + dx) * 4
                    for c in 0..<4 { pixels[target + c] = rgba[source + c] }
                }
            }
        }
        for dy in -1...1 {
            for dx in -1...1 {
                let offset = ((y + dy) * width + x + dx) * 4
                for channel in 0..<4 { pixels[offset + channel] = 255 }
            }
        }
        try progress(LoadingStep(title: "Texture atlas", completed: images.count, total: images.count))
        return Self(width: width, height: height, pixels: pixels, tiles: tiles)
    }
    package init(width: Int, height: Int, pixels: [UInt8], tiles: [String: AtlasTile]) {
        self.width = width
        self.height = height
        self.pixels = pixels
        self.tiles = tiles
    }
}
