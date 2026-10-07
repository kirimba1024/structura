import Metal

struct MapTextureUpload {
    let patch: MapImagePatch
    let texture: any MTLTexture
    let bytesPerPixel: Int
    private var rowBytes: Int { (patch.rect.width*bytesPerPixel+255)/256*256 }
    private var byteCount: Int { rowBytes*patch.rect.height }

    static func encode(_ requests: [Self],device: any MTLDevice,command: any MTLCommandBuffer,
                       mipmaps: [any MTLTexture]) throws {
        let size = requests.reduce(0) { $0+$1.byteCount }
        guard let buffer = device.makeBuffer(length: size,options: .storageModeShared),
              let blit = command.makeBlitCommandEncoder() else { throw WorldError.invalid("Map upload is unavailable") }
        var offset = 0
        for request in requests {
            let rect = request.patch.rect,stride = rect.width*request.bytesPerPixel
            request.patch.pixels.withUnsafeBytes { bytes in
                for row in 0..<rect.height {
                    buffer.contents().advanced(by: offset+row*request.rowBytes)
                        .copyMemory(from: bytes.baseAddress!.advanced(by: row*stride),byteCount: stride)
                }
            }
            blit.copy(from: buffer,sourceOffset: offset,sourceBytesPerRow: request.rowBytes,sourceBytesPerImage: request.byteCount,
                sourceSize: MTLSize(width: rect.width,height: rect.height,depth: 1),to: request.texture,
                destinationSlice: 0,destinationLevel: 0,destinationOrigin: MTLOrigin(x: rect.x,y: rect.y,z: 0))
            offset += request.byteCount
        }
        for texture in mipmaps { blit.generateMipmaps(for: texture) }
        blit.endEncoding()
    }
}
