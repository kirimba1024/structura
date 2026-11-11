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
        var size: SIMD4<UInt32>
        var appearance: SIMD4<Float>
    }

    private struct FogStyle {
        var origin: SIMD4<Float>
        var size: SIMD4<UInt32>
        var envelope: SIMD4<Float>
        var aura: SIMD4<Float>
        var cavern: SIMD4<Float>
        var settings: SIMD4<Float>
        var lower: SIMD4<Float>
        var upper: SIMD4<Float>
    }

    private let device: any MTLDevice
    private let surface: any MTLRenderPipelineState
    private let composite: any MTLRenderPipelineState
    private let fog: any MTLRenderPipelineState
    private let depthWrite: any MTLDepthStencilState
    private var geometry: (id: UUID, contours: Bool, parts: [Part])?
    private var field: (id: UUID, buffer: any MTLBuffer, size: SIMD3<Int>)?
    private var normals: (any MTLTexture)?
    private var nearestDepth: (any MTLTexture)?
    private(set) var uploads = 0
    var bytes: Int {
        (geometry?.parts.reduce(0) { $0 + ($1.buffer?.length ?? 0) } ?? 0) + (field?.buffer.length ?? 0)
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
        fog = try pipeline("volumeScreenVertex", "volumeFogFragment")
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .greaterEqual
        descriptor.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: descriptor) else { throw WorldError.invalid("Unable to allocate volume depth state") }
        depthWrite = depth
    }

    func reset() {
        geometry = nil
        field = nil
        normals = nil
        nearestDepth = nil
    }

    private func fogColor(_ color: SIMD4<Float>, density: Float) -> SIMD4<Float> {
        func linear(_ value: Float) -> Float {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return SIMD4(linear(color.x), linear(color.y), linear(color.z), density)
    }

    func prepare(_ overlay: VolumeOverlay?, contours: Bool) throws {
        guard let overlay else {
            reset()
            return
        }
        guard geometry?.id != overlay.id || geometry?.contours != contours else { return }
        guard overlay.geometryBytes <= VolumeOverlay.pointLimit * MemoryLayout<SIMD4<Float>>.stride,
            overlay.parts.allSatisfy({ $0.points.count % 3 == 0 })
        else { throw WorldError.invalid("Invalid 3D volume geometry") }
        var parts: [Part] = []
        for part in overlay.parts {
            var buffer: (any MTLBuffer)?
            if !part.points.isEmpty, contours || part.kind == UInt32(RenderVolumeGround) {
                buffer = part.points.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
                guard buffer != nil else { throw WorldError.invalid("Unable to allocate 3D volume geometry") }
            }
            parts.append(Part(buffer: buffer, count: part.points.count, color: part.color, kind: part.kind))
        }
        if let value = overlay.field, field?.id != value.id {
            let size = value.size
            guard (0..<3).allSatisfy({ size[$0] > 0 }), value.cells.count <= 8_388_608,
                value.cells.count / size.x / size.y == size.z, value.cells.count % size.x == 0, value.cells.count / size.x % size.y == 0,
                size.x + size.y + size.z <= VolumeOverlay.traversalLimit
            else { throw WorldError.invalid("Invalid or oversized 3D volume field") }
            let buffer = value.cells.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            guard let buffer else { throw WorldError.invalid("Unable to allocate 3D volume field") }
            field = (value.id, buffer, size)
        }
        if overlay.field == nil { field = nil }
        geometry = (overlay.id, contours, parts)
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
        camera: CameraSnapshot, uniforms: any MTLBuffer, contours: Bool, density: Double, visibleArea: SIMD4<Int>?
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
        let opacity = min(
            VolumeOverlay.densityRange.upperBound, max(VolumeOverlay.densityRange.lowerBound, density.isFinite ? density : VolumeOverlay.defaultDensity))
        if let field, opacity > 0 {
            var style = FogStyle(
                origin: origin, size: SIMD4(UInt32(field.size.x), UInt32(field.size.y), UInt32(field.size.z), 0),
                envelope: .zero, aura: .zero, cavern: .zero,
                settings: SIMD4(Float(opacity), 0.18, 0, Float(field.size.x + field.size.y + field.size.z)),
                lower: .zero, upper: SIMD4(Float(field.size.x), Float(field.size.y), Float(field.size.z), 0))
            let volumes = overlay.parts.filter { $0.kind & UInt32(RenderVolumeFogMask) != 0 }
            if !volumes.isEmpty, volumes.allSatisfy({ $0.bounds != nil }) {
                let lower = volumes.compactMap(\.bounds).reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1.lower) }
                let upper = volumes.compactMap(\.bounds).reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1.upper) }
                style.lower = SIMD4(lower, 0)
                style.upper = SIMD4(upper, 0)
            }
            for part in geometry.parts {
                switch part.kind {
                case UInt32(RenderVolumeEnvelope): style.envelope = fogColor(part.color, density: 0.55)
                case UInt32(RenderVolumeAura): style.aura = fogColor(part.color, density: 0.85)
                case UInt32(RenderVolumeCavern): style.cavern = fogColor(part.color, density: 0.30)
                default: continue
                }
                style.size.w |= part.kind
            }
            if style.size.w != 0 {
                let encoder = try compositeEncoder()
                encoder.setRenderPipelineState(fog)
                encoder.setFragmentBuffer(field.buffer, offset: 0, index: 0)
                encoder.setFragmentBytes(&style, length: MemoryLayout<FogStyle>.stride, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                calls += 1
            }
        }
        let surfaces = geometry.parts.filter { $0.buffer != nil }
        guard !surfaces.isEmpty else { return (calls, quads) }
        try resize(width: target.width, height: target.height)
        guard let normals, let nearestDepth else { return (calls, quads) }
        var style = Style(origin: origin, tint: .zero, size: .zero, appearance: .zero)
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
                    part.kind == UInt32(RenderVolumeGround) ? 0.045 : 0, contours ? 0.7 * strength : 0,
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
