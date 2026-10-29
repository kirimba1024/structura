import Voxel
import Meshing
import Assets
import WorldModel
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

package enum ExportImages {
    private static let enlargedSideLimit = 2048
    private static let enlargedImageByteLimit = 16 << 20
    private static let enlargedTexturesByteLimit = 64 << 20

    package static func png(_ pixels: [UInt8],width: Int,height: Int) throws -> Data {
        guard let image = PixelImage.rgba(Data(pixels),width: width,height: height) else { throw WorldError.invalid("Invalid export image") }
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil) else { throw WorldError.invalid("PNG export is unavailable") }
        CGImageDestinationAddImage(writer,image,nil)
        guard CGImageDestinationFinalize(writer) else { throw WorldError.invalid("PNG encoding failed") }
        return bytes as Data
    }

    package static func textures(_ materials: MaterialLibrary,used: Set<Int>,opacity: Bool = false,pixelScale: Int = 1) throws -> [Int: Data] {
        guard pixelScale > 0 else { throw WorldError.invalid("Invalid export texture scale") }
        let byteLimit = min(enlargedImageByteLimit,enlargedTexturesByteLimit/max(1,used.count))
        var result: [Int: Data] = [:]
        func encode(_ pixels: [UInt8],width: Int,height: Int) throws -> Data {
            guard width > 0,height > 0,width <= Int.max/4,height <= Int.max/(width*4),pixels.count == width*height*4 else {
                throw WorldError.invalid("Invalid export image")
            }
            var source = pixels
            if opacity {
                for index in stride(from: 0,to: source.count,by: 4) {
                    let value = source[index+3]
                    source[index] = value; source[index+1] = value; source[index+2] = value; source[index+3] = 255
                }
            }
            var scale = pixelScale
            while scale > 1 && (max(width,height) > enlargedSideLimit/scale || source.count > byteLimit/scale/scale) { scale /= 2 }
            guard scale > 1 else { return try png(source,width: width,height: height) }
            var expanded: [UInt8] = []
            expanded.reserveCapacity(source.count*scale*scale)
            for y in 0..<height {
                var row: [UInt8] = []
                row.reserveCapacity(width*scale*4)
                for offset in stride(from: y*width*4,to: (y+1)*width*4,by: 4) {
                    for _ in 0..<scale { row.append(contentsOf: source[offset..<offset+4]) }
                }
                for _ in 0..<scale { expanded.append(contentsOf: row) }
            }
            return try png(expanded,width: width*scale,height: height*scale)
        }
        for (i,tile) in materials.textures.enumerated() where used.contains(i) {
            result[i] = try encode(tile.rgba,width: TexturePixels.side,height: TexturePixels.side)
        }
        if used.contains(-1),let atlas = materials.objects?.atlas { result[-1] = try encode(atlas.pixels,width: atlas.width,height: atlas.height) }
        return result
    }
}
