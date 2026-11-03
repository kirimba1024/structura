import Atlas
import Concurrency
import CoreGraphics
import Foundation
import WorldModel

enum WorldAtlasRaster {
    static let work = WorkPool(name: "Atlas raster", count: 1, priority: .maintenance)

    nonisolated static func bitmap(_ image: WorldAtlasImage, paper: SIMD4<Float>, check: @Sendable () throws -> Void = {}) throws -> CGImage {
        let pixels = try image.pixels(paper: paper, check: check)
        let side = image.key.side
        guard let provider = CGDataProvider(data: pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
            let result = CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw WorldError.invalid("Unable to create the atlas image") }
        return result
    }
}
