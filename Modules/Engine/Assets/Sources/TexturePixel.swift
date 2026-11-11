import CoreGraphics
import Foundation

package struct TexturePixel: Equatable, Sendable {
    package let x: Int
    package let y: Int
    package let rgba: SIMD4<UInt8>
    package var hex: String { String(format: "#%02X%02X%02X%02X", rgba.x, rgba.y, rgba.z, rgba.w) }

    package static func rgba(_ image: CGImage) -> Data? {
        var bytes = Data(count: image.width * image.height * 4)
        let rendered = bytes.withUnsafeMutableBytes { data -> Bool in
            guard
                let context = CGContext(
                    data: data.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard rendered else { return nil }
        bytes.withUnsafeMutableBytes { (data: UnsafeMutableRawBufferPointer) in
            for index in stride(from: 0, to: data.count, by: 4) {
                let alpha = Int(data[index + 3])
                for channel in 0..<3 { data[index + channel] = alpha == 0 ? 0 : UInt8(clamping: (Int(data[index + channel]) * 255 + alpha / 2) / alpha) }
            }
        }
        return bytes
    }

    package static func read(_ image: CGImage, x: Int, y: Int) -> Self? {
        guard let pixels = rgba(image) else { return nil }
        return read(pixels, width: image.width, height: image.height, x: x, y: y)
    }

    package static func read(_ texture: ResourceTexture, at point: CGPoint, in size: CGSize) -> Self? {
        guard let position = position(point, in: size, width: texture.image.width, height: texture.image.height) else { return nil }
        return read(texture.pixels, width: texture.image.width, height: texture.image.height, x: position.x, y: position.y)
    }

    package static func read(_ image: CGImage, at point: CGPoint, in size: CGSize) -> Self? {
        guard let position = position(point, in: size, width: image.width, height: image.height) else { return nil }
        return read(image, x: position.x, y: position.y)
    }

    private static func read(_ pixels: Data, width: Int, height: Int, x: Int, y: Int) -> Self? {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        let offset = (x + y * width) * 4
        return Self(x: x, y: y, rgba: SIMD4(pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3]))
    }

    private static func position(_ point: CGPoint, in size: CGSize, width: Int, height: Int) -> SIMD2<Int>? {
        guard size.width > 0, size.height > 0, point.x.isFinite, point.y.isFinite else { return nil }
        let scale = min(size.width / CGFloat(width), size.height / CGFloat(height))
        let x = (point.x - (size.width - CGFloat(width) * scale) / 2) / scale
        let y = (point.y - (size.height - CGFloat(height) * scale) / 2) / scale
        guard x >= 0, y >= 0, x < CGFloat(width), y < CGFloat(height) else { return nil }
        return SIMD2(Int(x), Int(y))
    }
}
