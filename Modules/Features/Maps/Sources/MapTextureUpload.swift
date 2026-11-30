import MapsCore
import Meshing
import Metal
import WorldModel

package struct MapTextureUpload {
    package struct Prepared: @unchecked Sendable {
        fileprivate let buffer: any MTLBuffer
        fileprivate let requests: [MapTextureUpload]

        package func encode(command: any MTLCommandBuffer, mipmaps: [any MTLTexture]) throws {
            guard let blit = command.makeBlitCommandEncoder() else { throw WorldError.invalid("Map upload is unavailable") }
            var offset = 0
            for request in requests {
                let rect = request.patch.rect
                blit.copy(
                    from: buffer, sourceOffset: offset, sourceBytesPerRow: request.rowBytes, sourceBytesPerImage: request.byteCount,
                    sourceSize: MTLSize(width: rect.width, height: rect.height, depth: 1), to: request.texture,
                    destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: rect.x, y: rect.y, z: 0))
                offset += request.byteCount
            }
            for texture in mipmaps where texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
            blit.endEncoding()
        }
    }

    package let patch: MapImagePatch
    package let texture: any MTLTexture
    package let bytesPerPixel: Int
    private var rowBytes: Int { (patch.rect.width * bytesPerPixel + 255) / 256 * 256 }
    private var byteCount: Int { rowBytes * patch.rect.height }

    package static func prepare(
        _ requests: [Self], device: any MTLDevice, check: @Sendable () throws -> Void = {}
    ) throws -> Prepared {
        var size = 0
        for request in requests {
            try check()
            try request.validate()
            let total = size.addingReportingOverflow(request.byteCount)
            guard !total.overflow else { throw WorldError.invalid("Map upload exceeds its numeric range") }
            size = total.partialValue
        }
        try check()
        guard let buffer = device.makeBuffer(length: size, options: .storageModeShared) else { throw WorldError.invalid("Map upload is unavailable") }
        var offset = 0
        for request in requests {
            let rect = request.patch.rect
            let stride = rect.width * request.bytesPerPixel
            try request.patch.pixels.withUnsafeBytes { bytes in
                for row in 0..<rect.height {
                    if row & 63 == 0 { try check() }
                    buffer.contents().advanced(by: offset + row * request.rowBytes)
                        .copyMemory(from: bytes.baseAddress!.advanced(by: row * stride), byteCount: stride)
                }
            }
            offset += request.byteCount
        }
        try check()
        return Prepared(buffer: buffer, requests: requests)
    }

    private func validate() throws {
        let rect = patch.rect
        let expectedBytes: Int
        switch texture.pixelFormat {
        case .rgba8Unorm_srgb: expectedBytes = 4
        case .r16Uint: expectedBytes = 2
        default: throw WorldError.invalid("Invalid map upload texture format")
        }
        guard bytesPerPixel == expectedBytes, rect.x >= 0, rect.y >= 0, rect.width > 0, rect.height > 0,
            rect.x <= texture.width, rect.width <= texture.width - rect.x,
            rect.y <= texture.height, rect.height <= texture.height - rect.y,
            rect.width <= (Int.max - 255) / bytesPerPixel, rect.height <= Int.max / rowBytes,
            patch.pixels.count == rect.width * rect.height * bytesPerPixel
        else {
            throw WorldError.invalid("Map upload dimensions do not match its data")
        }
    }
    package init(patch: MapImagePatch, texture: any MTLTexture, bytesPerPixel: Int) {
        self.patch = patch
        self.texture = texture
        self.bytesPerPixel = bytesPerPixel
    }
}
