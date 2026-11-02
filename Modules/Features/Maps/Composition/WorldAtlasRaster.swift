import Atlas
import CoreGraphics
import Foundation

enum WorldAtlasRaster {
    nonisolated static func bitmap(_ image: WorldAtlasImage, paper: SIMD4<Float>) -> CGImage? {
        let side = image.key.side
        guard let colors = CGDataProvider(data: image.rgba as CFData),
            let coverage = CGDataProvider(data: image.known as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let backgroundSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
            let background = CGColor(colorSpace: backgroundSpace, components: [CGFloat(paper.x), CGFloat(paper.y), CGFloat(paper.z), CGFloat(paper.w)]),
            let terrain = CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: colors,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent),
            let mask = CGImage(
                maskWidth: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                provider: coverage, decode: [1, 0], shouldInterpolate: false),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.saveGState()
        context.clip(to: rect, mask: mask)
        context.setFillColor(background)
        context.fill(rect)
        context.restoreGState()
        context.setBlendMode(.sourceAtop)
        context.draw(terrain, in: rect)
        return context.makeImage()
    }
}
