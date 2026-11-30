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

    package struct Upload: @unchecked Sendable {
        fileprivate let update: MapTextureUpdate
        fileprivate let state: MapTextureState
        fileprivate let colors: any MTLTexture
        fileprivate let indices: any MTLTexture
        fileprivate let atlas: any MTLTexture
        fileprivate let data: MapTextureUpload.Prepared?
    }

    package struct UploadSource: @unchecked Sendable {
        fileprivate let device: any MTLDevice
        fileprivate let identity: UUID?
        fileprivate let colors: (any MTLTexture)?
        fileprivate let indices: (any MTLTexture)?
        fileprivate let atlas: (any MTLTexture)?

        package func prepare(_ update: MapTextureUpdate, state: MapTextureState, check: @Sendable () throws -> Void = {}) throws -> Upload {
            guard identity == update.previousID, state.renderID == update.renderID else {
                throw WorldError.invalid("Map upload no longer matches the displayed image")
            }
            try check()
            let color =
                try update.replaceColors
                ? MapMetalRenderer.texture(device: device, width: update.imageSize.x, height: update.imageSize.y, format: .rgba8Unorm_srgb, mipmapped: true)
                : colors
            try check()
            let index =
                try update.replaceIndices
                ? MapMetalRenderer.texture(device: device, width: update.gridSize.x, height: update.gridSize.y, format: .r16Uint) : indices
            try check()
            let image =
                try update.replaceAtlas
                ? MapMetalRenderer.texture(device: device, width: 2048, height: update.atlasRows * 16, format: .rgba8Unorm_srgb, mipmapped: true) : atlas
            guard let color, let index, let image else { throw WorldError.invalid("Map upload is unavailable") }
            let requests =
                update.colors.map { MapTextureUpload(patch: $0, texture: color, bytesPerPixel: 4) }
                + update.indices.map { MapTextureUpload(patch: $0, texture: index, bytesPerPixel: 2) }
                + update.atlas.map { MapTextureUpload(patch: $0, texture: image, bytesPerPixel: 4) }
            let data = try requests.isEmpty ? nil : MapTextureUpload.prepare(requests, device: device, check: check)
            try check()
            return Upload(update: update, state: state, colors: color, indices: index, atlas: image, data: data)
        }
    }

    private static let pipelines = Mutex<[UInt64: Pipeline]>([:])
    static func clearColor(for projection: OrthographicProjection) -> MTLClearColor {
        let shade = Double(MapPresentation.backgroundShade(for: projection))
        return MTLClearColorMake(shade, shade, shade, 1)
    }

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
    package var uploadSource: UploadSource { UploadSource(device: device, identity: identity, colors: colors, indices: indices, atlas: atlas) }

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
        try install(uploadSource.prepare(update, state: state), onFailure: onFailure)
    }

    package func install(_ upload: Upload, onFailure: (@Sendable (String) -> Void)? = nil) throws {
        let update = upload.update
        guard identity == update.previousID, upload.colors.device.registryID == device.registryID else {
            throw WorldError.invalid("Map upload no longer matches the displayed image")
        }
        if let data = upload.data {
            guard let command = queue.makeCommandBuffer() else { throw WorldError.invalid("Map upload is unavailable") }
            try data.encode(
                command: command, mipmaps: (update.colors.isEmpty ? [] : [upload.colors]) + (update.atlas.isEmpty ? [] : [upload.atlas]))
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
        colors = upload.colors
        indices = upload.indices
        atlas = upload.atlas
        identity = update.renderID
        textureState = upload.state
    }

    @discardableResult package func encode(
        frame: MapFrame, region: MapViewRegion, size: CGSize, descriptor: MTLRenderPassDescriptor, command: any MTLCommandBuffer
    ) -> Bool {
        guard let colors, let indices, let atlas, let color = descriptor.colorAttachments[0] else { return false }
        color.loadAction = .clear
        color.clearColor = Self.clearColor(for: region.projection)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        let rect = MapPresentation.rasterRect(for: frame, in: region, size: CGSize(width: 1, height: 1))
        var uniforms = Uniforms(
            rect: SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)),
            atlasSize: SIMD2(Float(atlas.width), Float(atlas.height)), pixelsPerBlock: Float(size.width * rect.width / Double(frame.width)),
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
        pass.colorAttachments[0].storeAction = .store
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

    private static func texture(device: any MTLDevice, width: Int, height: Int, format: MTLPixelFormat, mipmapped: Bool = false) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead]
        guard let value = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Map image is too large") }
        return value
    }
}
