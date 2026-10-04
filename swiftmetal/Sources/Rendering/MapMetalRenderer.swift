import Foundation
import Metal
import CoreGraphics

final class MapMetalRenderer {
    struct Uniforms {
        var rect: SIMD4<Float>
        var atlasSize: SIMD2<Float>
        var pixelsPerBlock: Float
        var textured: UInt32
    }
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private var colors: (any MTLTexture)?
    private var indices: (any MTLTexture)?
    private var atlas: (any MTLTexture)?
    private var identity: UUID?
    private(set) var uploads = 0

    init(device: any MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue(),let library = try? device.makeDefaultLibrary(bundle: .main) else { throw WorldError.invalid("Map graphics are unavailable") }
        self.queue = queue
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "mapVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "mapFragment")
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm_srgb
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .sourceAlpha; color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.sourceAlphaBlendFactor = .one; color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    func prepare(_ frame: MapFrame) throws {
        guard identity != frame.renderID else { return }
        guard let command = queue.makeCommandBuffer() else { throw WorldError.invalid("Map upload is unavailable") }
        let color = try texture(width: frame.imageWidth,height: frame.imageHeight,format: .rgba8Unorm_srgb,mipmapped: true)
        frame.pixels.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress { color.replace(region: MTLRegionMake2D(0,0,color.width,color.height),mipmapLevel: 0,withBytes: base,bytesPerRow: color.width*4) }
        }
        let index = try texture(width: frame.width,height: frame.height,format: .r16Uint)
        let values = frame.textures?.indices ?? [UInt16](repeating: 0,count: frame.width*frame.height)
        values.withUnsafeBytes { bytes in
            index.replace(region: MTLRegionMake2D(0,0,index.width,index.height),mipmapLevel: 0,withBytes: bytes.baseAddress!,bytesPerRow: index.width*2)
        }
        let tiles = frame.textures?.tiles ?? []
        let columns = min(128,max(1,tiles.count)),rows = max(1,(tiles.count+columns-1)/columns)
        let image = try texture(width: columns*16,height: rows*16,format: .rgba8Unorm_srgb,mipmapped: true)
        for (number,tile) in tiles.enumerated() {
            tile.pixels.withUnsafeBytes { bytes in
                image.replace(region: MTLRegionMake2D(number%columns*16,number/columns*16,16,16),mipmapLevel: 0,withBytes: bytes.baseAddress!,bytesPerRow: 64)
            }
        }
        if tiles.isEmpty {
            let empty = [UInt8](repeating: 0,count: 1024)
            empty.withUnsafeBytes { image.replace(region: MTLRegionMake2D(0,0,16,16),mipmapLevel: 0,withBytes: $0.baseAddress!,bytesPerRow: 64) }
        }
        guard let blit = command.makeBlitCommandEncoder() else { throw WorldError.invalid("Map upload is unavailable") }
        blit.generateMipmaps(for: color); blit.generateMipmaps(for: image); blit.endEncoding()
        command.commit()
        colors = color; indices = index; atlas = image; identity = frame.renderID; uploads += 1
    }

    func encode(frame: MapFrame,region: MapViewRegion,size: CGSize,descriptor: MTLRenderPassDescriptor,command: any MTLCommandBuffer) {
        guard let colors,let indices,let atlas,let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        let p = region.coordinates(frame.region.center),width = frame.region.span/region.span,height = frame.region.height/region.height
        var uniforms = Uniforms(rect: SIMD4(Float(p.x-width/2),Float(p.y-height/2),Float(width),Float(height)),
            atlasSize: SIMD2(Float(atlas.width),Float(atlas.height)),pixelsPerBlock: Float(size.width*width/Double(frame.width)),
            textured: frame.textures == nil ? 0 : 1)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms,length: MemoryLayout<Uniforms>.stride,index: 0)
        encoder.setFragmentBytes(&uniforms,length: MemoryLayout<Uniforms>.stride,index: 0)
        encoder.setFragmentTexture(colors,index: 0); encoder.setFragmentTexture(indices,index: 1); encoder.setFragmentTexture(atlas,index: 2)
        encoder.drawPrimitives(type: .triangleStrip,vertexStart: 0,vertexCount: 4)
        encoder.endEncoding()
    }

    func snapshot(frame: MapFrame,region: MapViewRegion,width: Int,height: Int) throws -> RasterImage {
        try prepare(frame)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: width,height: height,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget]
        guard let target = device.makeTexture(descriptor: descriptor),let command = queue.makeCommandBuffer() else { throw WorldError.invalid("Map snapshot is unavailable") }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        encode(frame: frame,region: region,size: CGSize(width: width,height: height),descriptor: pass,command: command)
        command.commit(); command.waitUntilCompleted()
        if let error = command.error { throw error }
        var pixels = [UInt8](repeating: 0,count: width*height*4)
        pixels.withUnsafeMutableBytes { bytes in
            target.getBytes(bytes.baseAddress!,bytesPerRow: width*4,from: MTLRegionMake2D(0,0,width,height),mipmapLevel: 0)
        }
        for i in stride(from: 0,to: pixels.count,by: 4) { pixels.swapAt(i,i+2) }
        return RasterImage(width: width,height: height,pixels: pixels)
    }

    private func texture(width: Int,height: Int,format: MTLPixelFormat,mipmapped: Bool = false) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format,width: width,height: height,mipmapped: mipmapped)
        descriptor.storageMode = .shared; descriptor.usage = [.shaderRead]
        guard let value = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Map image is too large") }
        return value
    }
}
