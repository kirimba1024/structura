import Foundation
import Metal
import Synchronization
import WorldModel

package final class MapImagePresenter {
    package struct Pipeline: @unchecked Sendable {
        fileprivate let state: any MTLRenderPipelineState
    }
    private static let pipelines = Mutex<[UInt64: Pipeline]>([:])
    private enum Argument: Int { case image = 0 }
    package let device: any MTLDevice
    package let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    package private(set) var textureAllocations = 0

    package init(device: any MTLDevice, pipeline: Pipeline) throws {
        guard pipeline.state.device.registryID == device.registryID, let queue = device.makeCommandQueue() else {
            throw WorldError.invalid("Isometric map graphics are unavailable")
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline.state
    }

    package static func preparePipeline(device: any MTLDevice) throws -> Pipeline {
        try pipelines.withLock { cached in
            if let pipeline = cached[device.registryID] { return pipeline }
            let library = try device.makeDefaultLibrary(bundle: .module)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "mapImageVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "mapImageFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            let pipeline = Pipeline(state: try device.makeRenderPipelineState(descriptor: descriptor))
            if cached.count >= 2, let key = cached.keys.first { cached.removeValue(forKey: key) }
            cached[device.registryID] = pipeline
            return pipeline
        }
    }

    package func target(size: SIMD2<Int>, reusing texture: (any MTLTexture)?) throws -> any MTLTexture {
        if let texture, texture.width == size.x, texture.height == size.y { return texture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: size.x, height: size.y, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .renderTarget]
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Isometric map image is too large") }
        textureAllocations += 1
        return texture
    }

    @discardableResult package func encode(image: any MTLTexture, rect: SIMD4<Float>, descriptor: MTLRenderPassDescriptor, command: any MTLCommandBuffer)
        -> Bool
    {
        guard let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        var rect = rect
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: Argument.image.rawValue)
        encoder.setFragmentTexture(image, index: Argument.image.rawValue)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        return true
    }
}
