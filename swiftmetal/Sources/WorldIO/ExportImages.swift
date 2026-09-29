import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ExportImages {
    static func png(_ pixels: [UInt8],width: Int,height: Int) throws -> Data {
        guard width > 0,height > 0,pixels.count == width*height*4,
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width,height: height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: width*4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),provider: provider,decode: nil,shouldInterpolate: false,intent: .defaultIntent) else { throw WorldError.invalid("Invalid export image") }
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil) else { throw WorldError.invalid("PNG export is unavailable") }
        CGImageDestinationAddImage(writer,image,nil)
        guard CGImageDestinationFinalize(writer) else { throw WorldError.invalid("PNG encoding failed") }
        return bytes as Data
    }

    static func textures(_ materials: MaterialLibrary,used: Set<Int>) throws -> [Int: Data] {
        var result: [Int: Data] = [:]
        for (i,tile) in materials.textures.enumerated() where used.contains(i) { result[i] = try png(tile.rgba,width: 16,height: 16) }
        if used.contains(-1),let atlas = materials.objects?.atlas { result[-1] = try png(atlas.pixels,width: atlas.width,height: atlas.height) }
        return result
    }
}
