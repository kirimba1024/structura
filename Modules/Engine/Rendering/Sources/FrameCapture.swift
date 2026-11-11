import Assets
import CoreGraphics
import Foundation
import ImageIO
import Meshing
import Metal
import UniformTypeIdentifiers
import WorldModel

package struct FrameCapture: @unchecked Sendable {
    package let buffer: any MTLBuffer
    package let width: Int
    package let height: Int
    package let stride: Int
    package let path: URL

    package func save() throws {
        let source = buffer.contents().bindMemory(to: UInt8.self, capacity: stride * height)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let from = y * stride + x * 4
                let to = (y * width + x) * 4
                rgba[to] = source[from + 2]
                rgba[to + 1] = source[from + 1]
                rgba[to + 2] = source[from]
                rgba[to + 3] = 255
            }
        }
        guard let image = PixelImage.rgba(Data(rgba), width: width, height: height),
            let destination = CGImageDestinationCreateWithURL(path as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw WorldError.invalid("Unable to create frame capture") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw WorldError.invalid("Unable to save frame capture") }
    }
    package init(buffer: any MTLBuffer, width: Int, height: Int, stride: Int, path: URL) {
        self.buffer = buffer
        self.width = width
        self.height = height
        self.stride = stride
        self.path = path
    }
}
