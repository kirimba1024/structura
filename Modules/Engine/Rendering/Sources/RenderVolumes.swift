import Foundation
import Meshing
import Metal
import RenderStyle
import WorldModel
import simd

final class RenderVolumes {
    private struct Part {
        let buffer: (any MTLBuffer)?
        let count: Int
        let color: SIMD4<Float>
        let kind: UInt32
    }

    private struct Style {
        var origin: SIMD4<Float>
        var tint: SIMD4<Float>
        var appearance: SIMD4<Float>
    }

    private let device: any MTLDevice
    private let surface: any MTLRenderPipelineState
    private let composite: any MTLRenderPipelineState
    private let depthWrite: any MTLDepthStencilState
    private var geometry: (id: UUID, parts: [Part])?
    private var normals: (any MTLTexture)?
    private var nearestDepth: (any MTLTexture)?
    private(set) var uploads = 0
    var bytes: Int {
        (geometry?.parts.reduce(0) { $0 + ($1.buffer?.length ?? 0) } ?? 0)
            + (normals.map { $0.width * $0.height * 8 } ?? 0)
    }

    init(device: any MTLDevice, library: any MTLLibrary) throws {
        self.device = device
        func pipeline(_ vertex: String, _ fragment: String, nearest: Bool = false) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = nearest ? .rgba8Unorm : .bgra8Unorm_srgb
            descriptor.depthAttachmentPixelFormat = nearest ? .depth32Float : .invalid
            if !nearest {
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        surface = try pipeline("volumeSurfaceVertex", "volumeSurfaceFragment", nearest: true)
        composite = try pipeline("volumeScreenVertex", "volumeCompositeFragment")
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .greaterEqual
        descriptor.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: descriptor) else { throw WorldError.invalid("Unable to allocate volume depth state") }
        depthWrite = depth
    }

    func reset() {
        geometry = nil
        normals = nil
        nearestDepth = nil
    }

    private func linearColor(_ color: SIMD4<Float>) -> SIMD4<Float> {
        func linear(_ value: Float) -> Float {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return SIMD4(linear(color.x), linear(color.y), linear(color.z), color.w)
    }

    func prepare(_ overlay: VolumeOverlay?) throws {
        guard let overlay else {
            reset()
            return
        }
        guard geometry?.id != overlay.id else { return }
        guard overlay.geometryBytes <= VolumeOverlay.pointLimit * MemoryLayout<SIMD4<Float>>.stride,
            overlay.parts.allSatisfy({ $0.points.count % 3 == 0 })
        else { throw WorldError.invalid("Invalid 3D volume geometry") }
        var parts: [Part] = []
        for part in overlay.parts {
            var buffer: (any MTLBuffer)?
            if !part.points.isEmpty {
                buffer = part.points.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
                guard buffer != nil else { throw WorldError.invalid("Unable to allocate 3D volume geometry") }
            }
            parts.append(Part(buffer: buffer, count: part.points.count, color: linearColor(part.color), kind: part.kind))
        }
        geometry = (overlay.id, parts)
        if !parts.contains(where: { $0.buffer != nil }) {
            normals = nil
            nearestDepth = nil
        }
        uploads += 1
    }

    private func resize(width: Int, height: Int) throws {
        let scale = min(1, sqrt(Double(2_097_152) / Double(width * height)))
        let w = max(1, Int(Double(width) * scale))
        let h = max(1, Int(Double(height) * scale))
        guard normals?.width != w || normals?.height != h else { return }
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.renderTarget, .shaderRead]
            guard let result = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Unable to allocate 3D volume surfaces") }
            return result
        }
        let color = try texture(.rgba8Unorm)
        let depth = try texture(.depth32Float)
        normals = color
        nearestDepth = depth
    }

    func draw(
        _ overlay: VolumeOverlay, command: any MTLCommandBuffer, target: any MTLTexture, sceneDepth: any MTLTexture,
        camera: CameraSnapshot, uniforms: any MTLBuffer, contours: Bool, visibleArea: SIMD4<Int>?
    ) throws -> (calls: Int, quads: Int) {
        guard let geometry, geometry.id == overlay.id else { return (0, 0) }
        let origin = SIMD4(SIMD3<Float>(overlay.origin.vector - camera.position), Float(0))
        func compositeEncoder() throws -> any MTLRenderCommandEncoder {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .load
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw WorldError.invalid("Unable to composite 3D volumes") }
            encoder.setFragmentBuffer(uniforms, offset: 0, index: 1)
            encoder.setFragmentTexture(sceneDepth, index: 2)
            if let area = visibleArea {
                let x = max(0, min(target.width - 1, area.x))
                let y = max(0, min(target.height - 1, area.y))
                encoder.setScissorRect(MTLScissorRect(x: x, y: y, width: max(1, min(target.width - x, area.z)), height: max(1, min(target.height - y, area.w))))
            }
            return encoder
        }
        var calls = 0
        var quads = 0
        let surfaces = geometry.parts.filter { $0.buffer != nil }
        guard !surfaces.isEmpty else { return (calls, quads) }
        try resize(width: target.width, height: target.height)
        guard let normals, let nearestDepth else { return (calls, quads) }
        var style = Style(origin: origin, tint: .zero, appearance: .zero)
        for part in surfaces {
            for back in contours && part.kind != UInt32(RenderVolumeGround) ? [false, true] : [false] {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = normals
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
                pass.depthAttachment.texture = nearestDepth
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.storeAction = .store
                pass.depthAttachment.clearDepth = 0
                guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw WorldError.invalid("Unable to encode 3D volume surfaces") }
                encoder.setRenderPipelineState(surface)
                encoder.setDepthStencilState(depthWrite)
                encoder.setFrontFacing(.counterClockwise)
                encoder.setCullMode(back ? .front : .none)
                encoder.setVertexBuffer(part.buffer, offset: 0, index: 0)
                encoder.setVertexBuffer(uniforms, offset: 0, index: 1)
                encoder.setVertexBytes(&style.origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: part.count)
                encoder.endEncoding()
                let compositeEncoder = try compositeEncoder()
                let strength: Float
                if geometry.parts.count == 1 || part.kind == UInt32(RenderVolumeEnvelope) {
                    strength = 1
                } else if part.kind == UInt32(RenderVolumeGround) {
                    strength = 0.8
                } else if part.kind == UInt32(RenderVolumeAura) {
                    strength = 0.65
                } else {
                    strength = 0.42
                }
                style.tint = part.color
                style.appearance = SIMD4(
                    part.kind == UInt32(RenderVolumeGround) ? 0.045 : part.color.w, contours ? 0.7 * strength : 0,
                    contours ? 0.12 * strength : 0, back ? -strength : strength)
                compositeEncoder.setRenderPipelineState(composite)
                compositeEncoder.setFragmentTexture(normals, index: 0)
                compositeEncoder.setFragmentTexture(nearestDepth, index: 1)
                compositeEncoder.setFragmentBytes(&style, length: MemoryLayout<Style>.stride, index: 2)
                compositeEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                compositeEncoder.endEncoding()
                calls += 2
                quads += part.count / 6
            }
        }
        return (calls, quads)
    }
}
