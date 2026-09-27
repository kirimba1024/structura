import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct FrameCapture: @unchecked Sendable {
    let buffer: any MTLBuffer
    let width: Int
    let height: Int
    let stride: Int
    let path: URL

    func save() throws {
        let source = buffer.contents().bindMemory(to: UInt8.self, capacity: stride*height)
        var rgba = [UInt8](repeating: 0, count: width*height*4)
        for y in 0..<height { for x in 0..<width {
            let from = y*stride+x*4, to = (y*width+x)*4
            rgba[to] = source[from+2]; rgba[to+1] = source[from+1]; rgba[to+2] = source[from]; rgba[to+3] = 255
        } }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width*4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(path as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw WorldError.invalid("Unable to create frame capture") }
        CGImageDestinationAddImage(destination,image,nil)
        guard CGImageDestinationFinalize(destination) else { throw WorldError.invalid("Unable to save frame capture") }
    }
}
