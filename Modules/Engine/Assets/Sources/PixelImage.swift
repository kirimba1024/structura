import CoreGraphics
import Foundation
import ImageIO

package enum PixelImage {
    package static func png(_ data: Data, maximumWidth: Int, maximumHeight: Int, byteBudget: Int) -> CGImage? {
        guard byteBudget >= 0, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
            let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) == 1,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= maximumWidth, height <= maximumHeight
        else { return nil }
        let depth = properties[kCGImagePropertyDepth] as? Int ?? 8
        guard (1...16).contains(depth), width <= byteBudget / (depth > 8 ? 8 : 4) / height else { return nil }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary), image.width == width,
            image.height == height, max(image.bytesPerRow, width * 4) <= byteBudget / height
        else { return nil }
        return image
    }

    static func premultipliedRGBA(_ image: CGImage) -> [UInt8]? {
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
        return valid ? pixels : nil
    }

    package static func rgba(_ pixels: Data, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let row = width.multipliedReportingOverflow(by: 4)
        let size = row.partialValue.multipliedReportingOverflow(by: height)
        guard !row.overflow, !size.overflow, pixels.count == size.partialValue,
            let provider = CGDataProvider(data: pixels as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row.partialValue,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
