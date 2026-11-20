import CoreGraphics
import Foundation
import MapsCore
import Meshing
import Metal
import RenderStyle
import Synchronization
import WorldModel

package final class MapMetalRenderer {
    package struct Pipeline: @unchecked Sendable {
        fileprivate let state: any MTLRenderPipelineState
    }
    private static let pipelines = Mutex<[UInt64: Pipeline]>([:])
    package static let clearColor = MTLClearColorMake(Double(RenderMapUnknownShade), Double(RenderMapUnknownShade), Double(RenderMapUnknownShade), 1)

    package typealias Uniforms = RenderMapUniforms
    package let device: any MTLDevice
    package let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private var colors: (any MTLTexture)?
    private var indices: (any MTLTexture)?
    private var atlas: (any MTLTexture)?
    private var identity: UUID?
    package private(set) var uploads = 0
    package private(set) var textureAllocations = 0
    package private(set) var uploadedBytes = 0
    package private(set) var lastUploadBytes = 0
    package private(set) var textureState = MapTextureState()

    package init(device: any MTLDevice, pipeline: Pipeline? = nil) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw WorldError.invalid("Map graphics are unavailable") }
        self.queue = queue
        let prepared = try pipeline ?? Self.preparePipeline(device: device)
        guard prepared.state.device.registryID == device.registryID else { throw WorldError.invalid("Map graphics belong to another device") }
        self.pipeline = prepared.state
    }

    package static func preparePipeline(device: any MTLDevice) throws -> Pipeline {
        try pipelines.withLock { cached in
            if let pipeline = cached[device.registryID] { return pipeline }
            let library = try device.makeDefaultLibrary(bundle: .module)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "mapVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "mapFragment")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm_srgb
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            let pipeline = Pipeline(state: try device.makeRenderPipelineState(descriptor: descriptor))
            if cached.count >= 2, let key = cached.keys.first { cached.removeValue(forKey: key) }
            cached[device.registryID] = pipeline
            return pipeline
        }
    }

    package func prepare(_ frame: MapFrame) throws {
        guard identity != frame.renderID else { return }
        var state = textureState
        let update = try state.update(frame)
        try prepare(update, state: state)
    }

    package func prepare(_ update: MapTextureUpdate, state: MapTextureState, onFailure: (@Sendable (String) -> Void)? = nil) throws {
        guard identity == update.previousID, state.renderID == update.renderID else {
            throw WorldError.invalid("Map upload no longer matches the displayed image")
        }
        let color =
            try update.replaceColors
            ? texture(width: update.imageSize.x, height: update.imageSize.y, format: .rgba8Unorm_srgb, mipmapped: true) : colors
        let index =
            try update.replaceIndices
            ? texture(width: update.gridSize.x, height: update.gridSize.y, format: .r16Uint) : indices
        let image =
            try update.replaceAtlas
            ? texture(width: 2048, height: update.atlasRows * 16, format: .rgba8Unorm_srgb, mipmapped: true) : atlas
        guard let color, let index, let image else { throw WorldError.invalid("Map upload is unavailable") }
        let requests =
            update.colors.map { MapTextureUpload(patch: $0, texture: color, bytesPerPixel: 4) }
            + update.indices.map { MapTextureUpload(patch: $0, texture: index, bytesPerPixel: 2) }
            + update.atlas.map { MapTextureUpload(patch: $0, texture: image, bytesPerPixel: 4) }
        if !requests.isEmpty {
            guard let command = queue.makeCommandBuffer() else { throw WorldError.invalid("Map upload is unavailable") }
            try MapTextureUpload.encode(
                requests, device: device, command: command,
                mipmaps: (update.colors.isEmpty ? [] : [color]) + (update.atlas.isEmpty ? [] : [image]))
            if let onFailure {
                command.addCompletedHandler { completed in
                    if let error = completed.error { onFailure("Unable to upload the map image: " + error.localizedDescription) }
                }
            }
            command.commit()
            uploads += 1
        }
        textureAllocations += [update.replaceColors, update.replaceIndices, update.replaceAtlas].filter { $0 }.count
        lastUploadBytes = update.byteCount
        uploadedBytes += update.byteCount
        colors = color
        indices = index
        atlas = image
        identity = update.renderID
        textureState = state
    }

    @discardableResult package func encode(
        frame: MapFrame, region: MapViewRegion, size: CGSize, descriptor: MTLRenderPassDescriptor, command: any MTLCommandBuffer
    ) -> Bool {
        guard let colors, let indices, let atlas, let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        let p = region.coordinates(frame.region.center)
        let width = frame.region.span / region.span
        let height = frame.region.height / region.height
        var uniforms = Uniforms(
            rect: SIMD4(Float(p.x - width / 2), Float(p.y - height / 2), Float(width), Float(height)),
            atlasSize: SIMD2(Float(atlas.width), Float(atlas.height)), pixelsPerBlock: Float(size.width * width / Double(frame.width)),
            textured: frame.textures == nil ? 0 : 1)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(colors, index: 0)
        encoder.setFragmentTexture(indices, index: 1)
        encoder.setFragmentTexture(atlas, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        return true
    }

    package func snapshot(frame: MapFrame, region: MapViewRegion, width: Int, height: Int) throws -> RasterImage {
        try prepare(frame)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget]
        guard let target = device.makeTexture(descriptor: descriptor), let command = queue.makeCommandBuffer() else {
            throw WorldError.invalid("Map snapshot is unavailable")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = Self.clearColor
        guard encode(frame: frame, region: region, size: CGSize(width: width, height: height), descriptor: pass, command: command) else {
            throw WorldError.invalid("Unable to encode the map image")
        }
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            target.getBytes(bytes.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
        return RasterImage(width: width, height: height, pixels: pixels)
    }

    private func texture(width: Int, height: Int, format: MTLPixelFormat, mipmapped: Bool = false) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead]
        guard let value = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Map image is too large") }
        return value
    }
}
