import CoreGraphics
import Formats
import Foundation
import ImageIO
import Minecraft
import WorldModel

package struct ResourceTexture: Identifiable, Sendable {
    package let id: String
    package let image: CGImage
    package let pixels: Data
    package let png: Data
    package static let countLimit = 64
    package static let byteLimit = 32 << 20

    package static func load(_ names: Set<String>, archives: [URL], check: @Sendable () throws -> Void = {}) throws -> [Self] {
        guard let first = archives.first, !names.isEmpty else { return [] }
        guard names.count <= countLimit else { throw WorldError.invalid("Select fewer materials to inspect their textures") }
        try check()
        let archive = try ZipArchive(url: first, packs: Array(archives.dropFirst()))
        var result: [Self] = []
        var bytes = 0
        for name in names.sorted() {
            try check()
            let resource = ResourceIdentifier(name)
            guard !resource.path.isEmpty, !resource.path.hasPrefix("/"), !resource.path.split(separator: "/").contains("..") else {
                throw WorldError.invalid("Invalid texture path: " + name)
            }
            let path = "assets/\(resource.namespace)/textures/\(resource.path).png"
            guard let data = try archive.read(path, limit: byteLimit),
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
                (1...4096).contains(width), (1...4096).contains(height), width * height <= (byteLimit - bytes) / 4,
                let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { throw WorldError.invalid("Unable to read original texture: " + path) }
            let decodedBytes = image.bytesPerRow * image.height
            guard decodedBytes + data.count <= byteLimit - bytes else { throw WorldError.invalid("Original textures exceed the image memory limit") }
            bytes += decodedBytes + data.count
            guard let pixels = TexturePixel.rgba(image), let display = PixelImage.rgba(pixels, width: width, height: height) else {
                throw WorldError.invalid("Unable to decode original texture: " + path)
            }
            try check()
            result.append(Self(id: path, image: display, pixels: pixels, png: data))
        }
        return result
    }
}
