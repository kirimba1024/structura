import Voxel
import Meshing
import MapsCore
import Assets
import WorldModel
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

package enum ExportImages {
    package static func png(_ pixels: [UInt8],width: Int,height: Int) throws -> Data {
        guard let image = PixelImage.rgba(Data(pixels),width: width,height: height) else { throw WorldError.invalid("Invalid export image") }
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil) else { throw WorldError.invalid("PNG export is unavailable") }
        CGImageDestinationAddImage(writer,image,nil)
        guard CGImageDestinationFinalize(writer) else { throw WorldError.invalid("PNG encoding failed") }
        return bytes as Data
    }

    package static func textures(_ materials: MaterialLibrary,used: Set<Int>,opacity: Bool = false) throws -> [Int: Data] {
        var result: [Int: Data] = [:]
        func encode(_ pixels: [UInt8],width: Int,height: Int) throws -> Data {
            guard opacity else { return try png(pixels,width: width,height: height) }
            guard pixels.count.isMultiple(of: 4) else { throw WorldError.invalid("Invalid export image") }
            var alpha = pixels
            for index in stride(from: 0,to: alpha.count,by: 4) {
                let value = alpha[index+3]
                alpha[index] = value; alpha[index+1] = value; alpha[index+2] = value; alpha[index+3] = 255
            }
            return try png(alpha,width: width,height: height)
        }
        for (i,tile) in materials.textures.enumerated() where used.contains(i) { result[i] = try encode(tile.rgba,width: 16,height: 16) }
        if used.contains(-1),let atlas = materials.objects?.atlas { result[-1] = try encode(atlas.pixels,width: atlas.width,height: atlas.height) }
        return result
    }
}
