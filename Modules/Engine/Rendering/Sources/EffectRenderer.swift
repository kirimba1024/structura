import Meshing
import Metal
import RenderStyle
import WorldModel

final class EffectRenderer: @unchecked Sendable {
    private let pipeline: any MTLRenderPipelineState
    private let buffers: [any MTLBuffer]

    init(device: any MTLDevice, library: any MTLLibrary) throws {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "effectVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "effectFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        descriptor.depthAttachmentPixelFormat = .depth32Float
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        buffers = try (0..<Int(RenderFrameSlots)).map { _ in
            guard let buffer = device.makeBuffer(length: EntityEffect.frameLimit * MemoryLayout<RenderEffectUniforms>.stride, options: .storageModeShared)
            else {
                throw WorldError.invalid("Metal effect preview allocation failed")
            }
            return buffer
        }
    }

    func draw(_ effects: [EntityEffect], encoder: any MTLRenderCommandEncoder, camera: CameraSnapshot, slot: Int, time: Double, depth: any MTLDepthStencilState)
    {
        guard !effects.isEmpty else { return }
        let values = effects.prefix(EntityEffect.frameLimit).map {
            var value = RenderEffectUniforms()
            value.position = SIMD4(SIMD3<Float>($0.position - camera.position), $0.radius)
            value.color = SIMD4($0.color, 0)
            value.kind = UInt32($0.kind.rawValue)
            return value
        }
        values.withUnsafeBytes { buffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        var time = Float(time.isFinite ? time.truncatingRemainder(dividingBy: 4096) : 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(buffers[slot], offset: 0, index: 0)
        encoder.setVertexBytes(&time, length: MemoryLayout<Float>.size, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: values.count * Int(RenderEffectParticles))
    }
}
