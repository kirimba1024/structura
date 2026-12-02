import Meshing
import Metal
import RenderStyle
import WorldModel
import simd

final class EntityOutlines {
    struct Mask {
        let texture: any MTLTexture
        let area: SIMD4<Int>
        let radii: SIMD2<Float>
        let draws: Int
        let faces: Int
    }

    private struct Geometry {
        let shape: EntityShape
        let followsPreview: Bool
        let vertices: any MTLBuffer
        let count: Int
        let billboards: EntityBillboardBuffers?
        let bounds: [Bounds?]
    }

    private struct Bounds {
        let lower: SIMD3<Float>
        let upper: SIMD3<Float>

        func corners(origin: SIMD3<Float>, billboard: EntityPartTransform?, rotation: SIMD4<Float>) -> [SIMD3<Float>] {
            (0..<8).map { index in
                let point = SIMD3(
                    index & 1 == 0 ? lower.x : upper.x, index & 2 == 0 ? lower.y : upper.y, index & 4 == 0 ? lower.z : upper.z)
                let relative = (billboard?.point(point) ?? point) + origin
                guard rotation.z != 1 || rotation.w != 0 else { return relative }
                let x = relative.x - rotation.x
                let z = relative.z - rotation.y
                return SIMD3(rotation.x + x * rotation.z + z * rotation.w, relative.y, rotation.y - x * rotation.w + z * rotation.z)
            }
        }
    }

    private struct ScreenBounds {
        private var minimum = SIMD2<Float>(repeating: .infinity)
        private var maximum = SIMD2<Float>(repeating: -.infinity)

        mutating func include(_ corners: [SIMD3<Float>], camera: CameraFrame) {
            let parallel = camera.flags & RenderOrthographicProjection != 0
            let near = parallel ? 0 : camera.projection.z
            let forward = SIMD3(camera.forward.x, camera.forward.y, camera.forward.z)
            let depths = corners.map { simd_dot($0, forward) }
            guard depths.contains(where: { $0 >= near }) else { return }
            let right = SIMD3(camera.right.x, camera.right.y, camera.right.z)
            let up = SIMD3(camera.up.x, camera.up.y, camera.up.z)
            func project(_ point: SIMD3<Float>, depth: Float) -> SIMD2<Float> {
                SIMD2(simd_dot(point, right) * camera.projection.x, -simd_dot(point, up) * camera.projection.y) / depth
            }
            if parallel {
                guard depths.contains(where: { $0 <= 1 / camera.projection.z }) else { return }
                for corner in corners { include(project(corner, depth: 1)) }
                return
            }
            for index in corners.indices where depths[index] >= near { include(project(corners[index], depth: depths[index])) }
            for index in corners.indices where depths[index] < near {
                for axis in [1, 2, 4] {
                    let other = index ^ axis
                    guard depths[other] > near else { continue }
                    let fraction = (near - depths[index]) / (depths[other] - depths[index])
                    let clipped = corners[index] + (corners[other] - corners[index]) * fraction
                    include(project(clipped, depth: near))
                }
            }
        }

        private mutating func include(_ point: SIMD2<Float>) {
            minimum = min(minimum, point)
            maximum = max(maximum, point)
        }

        func area(viewport: SIMD2<Int>, radius: Float) -> SIMD4<Int>? {
            guard minimum.x.isFinite, minimum.y.isFinite, maximum.x.isFinite, maximum.y.isFinite else { return nil }
            let size = SIMD2<Float>(viewport)
            let padding = radius.rounded(.up) + 2
            let lower = simd_clamp((minimum + 1) * size * 0.5 - padding, .zero, size)
            let upper = simd_clamp((maximum + 1) * size * 0.5 + padding, .zero, size)
            let x = Int(lower.x.rounded(.down))
            let y = Int(lower.y.rounded(.down))
            let width = Int(upper.x.rounded(.up)) - x
            let height = Int(upper.y.rounded(.up)) - y
            return width > 0 && height > 0 ? SIMD4(x, y, width, height) : nil
        }
    }

    private let device: any MTLDevice
    private let maskPipeline: any MTLRenderPipelineState
    private let compositePipeline: any MTLRenderPipelineState
    private let samples: Int
    private var texture: (any MTLTexture)?
    private var multisample: (any MTLTexture)?
    private var geometry: [Geometry] = []

    init(device: any MTLDevice, library: any MTLLibrary) throws {
        self.device = device
        samples = device.supportsFamily(.apple4) && device.supportsTextureSampleCount(4) ? 4 : 1
        let mask = MTLRenderPipelineDescriptor()
        mask.vertexFunction = library.makeFunction(name: "entityMaskVertex")
        let constants = MTLFunctionConstantValues()
        var enabled = true
        constants.setConstantValue(&enabled, type: .bool, index: 4)
        mask.fragmentFunction = try library.makeFunction(name: "modelFragment", constantValues: constants)
        mask.rasterSampleCount = samples
        mask.colorAttachments[0].pixelFormat = .rg8Unorm
        mask.colorAttachments[0].isBlendingEnabled = true
        mask.colorAttachments[0].rgbBlendOperation = .max
        mask.colorAttachments[0].sourceRGBBlendFactor = .one
        mask.colorAttachments[0].destinationRGBBlendFactor = .one
        maskPipeline = try device.makeRenderPipelineState(descriptor: mask)

        let composite = MTLRenderPipelineDescriptor()
        composite.vertexFunction = library.makeFunction(name: "volumeScreenVertex")
        composite.fragmentFunction = library.makeFunction(name: "entityOutlineFragment")
        composite.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        composite.colorAttachments[0].isBlendingEnabled = true
        composite.colorAttachments[0].sourceRGBBlendFactor = .one
        composite.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        composite.colorAttachments[0].sourceAlphaBlendFactor = .one
        composite.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        compositePipeline = try device.makeRenderPipelineState(descriptor: composite)
    }

    func reset() {
        geometry.removeAll()
        texture = nil
        multisample = nil
    }

    func encodeMask(
        _ frame: borrowing DrawableFrame, command: any MTLCommandBuffer, materials: RenderMaterials,
        sceneCamera: CameraFrame, previewCamera: CameraFrame?, previewYaw: Float, animation: any MTLBuffer, slot: Int,
        previewInstalled: Bool = false
    ) throws -> Mask? {
        let showsEntities = frame.view.showsCreatures
        let auras = frame.auras.filter { aura in
            guard !aura.outlineSource.outlineFaces.isEmpty else { return false }
            if aura.followsPreview, !previewInstalled { return previewCamera != nil }
            return showsEntities
        }
        guard !auras.isEmpty else {
            reset()
            return nil
        }
        geometry.removeAll { ready in !auras.contains { $0.outlineSource === ready.shape && $0.followsPreview == ready.followsPreview } }
        let viewport = SIMD2(frame.texture.width, frame.texture.height)
        let pixelScale = frame.pixelScale
        let scale = pixelScale.isFinite && pixelScale > 0 ? pixelScale : 1
        var bounds = ScreenBounds()
        var radii = SIMD2<Float>.zero
        var draws: [(geometry: Geometry, camera: CameraFrame, origin: SIMD3<Float>, style: SIMD4<Float>)] = []
        for aura in auras {
            let ready = try load(aura)
            let preview = aura.followsPreview && !previewInstalled ? previewCamera : nil
            let camera = preview ?? sceneCamera
            let origin = SIMD3<Float>(aura.shape.origin - frame.camera.position)
            ready.billboards?.update(slot: slot, forward: frame.camera.forward, parentYaw: preview == nil ? 0 : previewYaw)
            let transforms = ready.billboards?.transforms(slot: slot)
            for (index, part) in ready.bounds.enumerated() {
                guard let part else { continue }
                let transform = index == 0 ? nil : transforms?[index - 1]
                bounds.include(part.corners(origin: origin, billboard: transform, rotation: camera.previewRotation), camera: camera)
            }
            let style = SIMD4<Float>(aura.selected ? 1 : 0, aura.selected ? 0 : 1, preview == nil ? 0 : 1, 0)
            if aura.selected {
                radii.x = 2.5 * scale
            } else {
                radii.y = 1.5 * scale
            }
            draws.append((ready, camera, origin, style))
        }
        guard let area = bounds.area(viewport: viewport, radius: max(radii.x, radii.y)) else { return nil }
        if let visibleArea = frame.visibleArea, Self.intersection(area, visibleArea) == nil { return nil }
        let color = try maskTexture(area: area, viewport: viewport)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = multisample ?? color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = multisample == nil ? .store : .multisampleResolve
        if multisample != nil { pass.colorAttachments[0].resolveTexture = color }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw WorldError.invalid("Unable to encode the entity outline mask")
        }
        defer { encoder.endEncoding() }
        encoder.label = "Entity outline mask"
        encoder.setRenderPipelineState(maskPipeline)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(area.z), height: Double(area.w), znear: 0, zfar: 1))
        encoder.setFragmentBuffer(animation, offset: 0, index: 0)
        encoder.setFragmentTexture(materials.texture, index: 0)
        encoder.setFragmentTexture(materials.objectTexture, index: 1)
        encoder.setFragmentTexture(materials.portalSky, index: 5)
        encoder.setFragmentTexture(materials.portalSurface, index: 6)
        encoder.setFragmentTexture(materials.blendMipTexture, index: 7)
        let width = Float(area.z)
        let height = Float(area.w)
        var crop = SIMD4(
            Float(viewport.x) / width, Float(viewport.y) / height,
            Float(viewport.x - 2 * area.x) / width - 1, 1 - Float(viewport.y - 2 * area.y) / height)
        encoder.setVertexBytes(&crop, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
        var faceCount = 0
        for draw in draws {
            let ready = draw.geometry
            var camera = draw.camera
            encoder.setVertexBuffer(ready.vertices, offset: 0, index: 0)
            encoder.setVertexBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
            encoder.setFragmentBytes(&camera, length: MemoryLayout<CameraFrame>.stride, index: 1)
            encoder.setVertexBuffer(ready.billboards?.buffers[slot] ?? ready.vertices, offset: 0, index: 3)
            var origin = SIMD4(draw.origin, 0)
            var style = draw.style
            encoder.setVertexBytes(&origin, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.setFragmentBytes(&style, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: ready.count)
            faceCount += ready.count / 6
        }
        return Mask(texture: color, area: area, radii: radii, draws: auras.count, faces: faceCount)
    }

    @discardableResult func composite(_ mask: Mask, visibleArea: SIMD4<Int>?, encoder: any MTLRenderCommandEncoder) -> Bool {
        let area = mask.area
        guard let scissor = Self.intersection(area, visibleArea ?? area) else { return false }
        encoder.setScissorRect(MTLScissorRect(x: scissor.x, y: scissor.y, width: scissor.z, height: scissor.w))
        encoder.setRenderPipelineState(compositePipeline)
        encoder.setFragmentTexture(mask.texture, index: 0)
        var parameters = SIMD4(Float(area.x), Float(area.y), mask.radii.x, mask.radii.y)
        encoder.setFragmentBytes(&parameters, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return true
    }

    private func load(_ aura: EntityAura) throws -> Geometry {
        let shape = aura.outlineSource
        if let ready = geometry.first(where: { $0.shape === shape && $0.followsPreview == aura.followsPreview }) { return ready }
        let source = try EntityPreview.surfaceVertices(shape.outlineFaces)
        var bounds = [Bounds?](repeating: nil, count: source.billboards.count + 1)
        for vertex in source.vertices {
            let index = Int(RenderPreviewBillboard(vertex.reference))
            let point = SIMD3(vertex.pointShade.x, vertex.pointShade.y, vertex.pointShade.z)
            let prior = bounds[index] ?? Bounds(lower: point, upper: point)
            bounds[index] = Bounds(lower: min(prior.lower, point), upper: max(prior.upper, point))
        }
        let vertices = source.vertices.withUnsafeBytes { bytes in
            bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
        }
        guard let vertices else { throw WorldError.invalid("Unable to upload the entity outline geometry") }
        let ready = Geometry(
            shape: shape, followsPreview: aura.followsPreview, vertices: vertices, count: source.vertices.count,
            billboards: try EntityBillboardBuffers.prepare(source.billboards, slots: Int(RenderFrameSlots), device: device), bounds: bounds)
        geometry.append(ready)
        return ready
    }

    private func maskTexture(area: SIMD4<Int>, viewport: SIMD2<Int>) throws -> any MTLTexture {
        let width = min(viewport.x, (area.z + 63) & ~63)
        let height = min(viewport.y, (area.w + 63) & ~63)
        if let texture, texture.width >= area.z, texture.height >= area.w, texture.width * texture.height <= width * height * 4 {
            return texture
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let color = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Unable to allocate the entity outline mask") }
        if samples > 1 {
            descriptor.storageMode = .memoryless
            descriptor.usage = .renderTarget
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = samples
            guard let resolved = device.makeTexture(descriptor: descriptor) else {
                throw WorldError.invalid("Unable to allocate multisample entity outlines")
            }
            multisample = resolved
        }
        texture = color
        return color
    }

    private static func intersection(_ a: SIMD4<Int>, _ b: SIMD4<Int>) -> SIMD4<Int>? {
        let x = max(a.x, b.x)
        let y = max(a.y, b.y)
        let width = min(a.x + a.z, b.x + b.z) - x
        let height = min(a.y + a.w, b.y + b.w) - y
        return width > 0 && height > 0 ? SIMD4(x, y, width, height) : nil
    }
}
