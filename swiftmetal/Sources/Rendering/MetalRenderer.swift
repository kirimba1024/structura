import Foundation
import Metal
import QuartzCore
import simd

struct DrawableFrame: @unchecked Sendable {
    let drawable: any CAMetalDrawable
    let camera: CameraSnapshot
    var selection: SelectionOverlay? = nil
    var bounds: BlockSelection? = nil
    var hover: OutlineBox? = nil
    var pending: BlockSelection? = nil
    var guides: GuideLines? = nil
    var view = ViewOptions()
    var clip = SIMD4<Float>.zero
    var clip2 = SIMD4<Float>.zero
}

struct ModelFrame: @unchecked Sendable {
    let texture: any MTLTexture
    var drawable: (any CAMetalDrawable)? = nil
    let eye: SIMD3<Float>
    let center: SIMD3<Float>
    let aspect: Float
}

private struct CameraFrame {
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    var forward: SIMD4<Float>
    var projection: SIMD4<Float>
    var clip: SIMD4<Float>
    var clip2: SIMD4<Float> = .zero
}

actor MetalRenderer: TerrainDestination {
    private struct Geometry {
        let opaque: (buffer: any MTLBuffer, count: Int)?
        let translucent: (buffer: any MTLBuffer, count: Int)?
        let objects: (buffer: any MTLBuffer, count: Int)?
        let margin: Float
        let bytes: Int
        let minimumY: Int
        let maximumY: Int
        let level: Int
    }
    nonisolated let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let opaquePipeline: any MTLRenderPipelineState
    private let waterPipeline: any MTLRenderPipelineState
    private let selectionPipeline: any MTLRenderPipelineState
    private let previewPipeline: any MTLRenderPipelineState
    private let guidePipeline: any MTLRenderPipelineState
    private let modelPipeline: any MTLRenderPipelineState
    private let modelBlendPipeline: any MTLRenderPipelineState
    private let guideBuffers: [any MTLBuffer]
    private var previewGeometry: (buffer: any MTLBuffer,count: Int,origin: BlockPosition)?
    private var previewRevision: UInt64 = 0
    private var model: (opaque: (buffer: any MTLBuffer,count: Int)?,translucent: (buffer: any MTLBuffer,count: Int)?)?
    private var modelRevision: UInt64 = 0
    private var modelDepth: (any MTLTexture)?
    private var modelInFlight = 0
    private let selectionDepth: any MTLDepthStencilState
    private let objectPipeline: any MTLRenderPipelineState
    private let objectTexture: any MTLTexture
    private let depthWrite: any MTLDepthStencilState
    private let depthRead: any MTLDepthStencilState
    private let uniforms: [any MTLBuffer]
    private let animationBuffers: [any MTLBuffer]
    private let animations: [TextureAnimation]
    private let animationBase: [SIMD4<UInt32>]
    private let animationStart: Double
    private let modelMargin: Float
    private let models: any MTLBuffer
    private let texture: any MTLTexture
    private var depth: (any MTLTexture)?
    private var geometry: [ColumnAddress: Geometry] = [:]
    private var demandRevision: UInt64 = 0
    private var requiredRevision: [ColumnAddress: UInt64] = [:]
    private var installedRevision: [ColumnAddress: UInt64] = [:]
    private var retained = Set<ColumnAddress>()
    private var freeSlots = [0,1,2]
    private var stopped = false
    private var finishWaiters: [CheckedContinuation<Void,Never>] = []
    private var metrics: FrameMetrics
    private var viewportPixels = [Int]()
    private var captureURL: URL?
    private var captureInFlight = false
    private var captureError: String?
    private let captureWriter = WorkPool(name: "Frame capture",count: 1)
    private(set) var bytes = 0
    private let byteLimit = 768 << 20

    init(device: any MTLDevice, materials: MaterialLibrary, openedAt: Double) throws {
        self.device = device
        guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { throw WorldError.invalid("Metal library is unavailable") }
        self.queue = queue
        func pipeline(blend: Bool,objects: Bool = false) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: objects ? "objectVertex" : "terrainVertex")
            descriptor.fragmentFunction = library.makeFunction(name: objects ? "objectFragment" : "terrainFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            descriptor.depthAttachmentPixelFormat = .depth32Float
            if blend {
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        opaquePipeline = try pipeline(blend: false); waterPipeline = try pipeline(blend: true)
        objectPipeline = try pipeline(blend: false,objects: true)
        let selectionDescriptor = MTLRenderPipelineDescriptor()
        selectionDescriptor.vertexFunction = library.makeFunction(name: "selectionVertex")
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "selectionFragment")
        selectionDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        selectionDescriptor.depthAttachmentPixelFormat = .depth32Float
        selectionDescriptor.colorAttachments[0].isBlendingEnabled = true
        selectionDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        selectionDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        selectionPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = library.makeFunction(name: "guideVertex")
        guidePipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.vertexFunction = library.makeFunction(name: "previewVertex")
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "previewFragment")
        previewPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.fragmentFunction = library.makeFunction(name: "modelFragment")
        modelBlendPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        selectionDescriptor.colorAttachments[0].isBlendingEnabled = false
        modelPipeline = try device.makeRenderPipelineState(descriptor: selectionDescriptor)
        guideBuffers = try (0..<3).map { _ in
            guard let buffer = device.makeBuffer(length: 64 << 10,options: .storageModeShared) else { throw WorldError.invalid("Metal guide allocation failed") }
            return buffer
        }
        let overlayDepth = MTLDepthStencilDescriptor()
        overlayDepth.depthCompareFunction = .always; overlayDepth.isDepthWriteEnabled = false
        selectionDepth = device.makeDepthStencilState(descriptor: overlayDepth)!
        let descriptor = MTLDepthStencilDescriptor(); descriptor.depthCompareFunction = .greaterEqual
        descriptor.isDepthWriteEnabled = true; depthWrite = device.makeDepthStencilState(descriptor: descriptor)!
        descriptor.isDepthWriteEnabled = false; depthRead = device.makeDepthStencilState(descriptor: descriptor)!
        uniforms = try (0..<3).map { _ in
            guard let buffer = device.makeBuffer(length: MemoryLayout<CameraFrame>.stride, options: .storageModeShared) else { throw WorldError.invalid("Metal uniform allocation failed") }; return buffer
        }
        animations = materials.animations; animationStart = openedAt
        animationBase = materials.textures.indices.map { SIMD4(UInt32($0),UInt32($0),0,0) }
        animationBuffers = try (0..<3).map { _ in
            guard let buffer = device.makeBuffer(length: max(1,materials.textures.count)*16,options: .storageModeShared) else { throw WorldError.invalid("Metal animation allocation failed") }
            return buffer
        }
        let td = MTLTextureDescriptor()
        td.textureType = .type2DArray; td.pixelFormat = .rgba8Unorm_srgb
        td.width = 16; td.height = 16; td.mipmapLevelCount = 5; td.arrayLength = materials.textures.count
        td.storageMode = .shared; td.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: td) else { throw WorldError.invalid("Metal texture allocation failed") }
        for (layer,tile) in materials.textures.enumerated() {
            for (level,pixels) in TextureMipmaps.build(tile.rgba).enumerated() {
                let width = 16 >> level
                pixels.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0,0,width,width),mipmapLevel: level,slice: layer,withBytes: $0.baseAddress!,bytesPerRow: width*4,bytesPerImage: width*width*4) }
            }
        }
        let atlas = materials.objects?.atlas
        let objectDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb,
            width: atlas?.width ?? 1,height: atlas?.height ?? 1,mipmapped: false)
        objectDescriptor.storageMode = .shared; objectDescriptor.usage = .shaderRead
        guard let objectTexture = device.makeTexture(descriptor: objectDescriptor) else { throw WorldError.invalid("Metal object atlas allocation failed") }
        if let atlas {
            atlas.pixels.withUnsafeBytes { objectTexture.replace(region: MTLRegionMake2D(0,0,atlas.width,atlas.height),mipmapLevel: 0,
                withBytes: $0.baseAddress!,bytesPerRow: atlas.width*4) }
        }
        self.objectTexture = objectTexture
        let shapes = materials.models?.quads ?? []
        guard let models = device.makeBuffer(length: max(1,shapes.count)*MemoryLayout<ModelQuad>.stride,options: .storageModeShared) else {
            throw WorldError.invalid("Metal model allocation failed")
        }
        if !shapes.isEmpty { shapes.withUnsafeBytes { models.contents().copyMemory(from: $0.baseAddress!,byteCount: $0.count) } }
        modelMargin = shapes.reduce(Float(0)) { margin,quad in
            [quad.p0,quad.p1,quad.p2,quad.p3].reduce(margin) { value,p in max(value,-p.x,-p.y,-p.z,p.x-1,p.y-1,p.z-1) }
        }
        self.models = models
        self.texture = texture; metrics = FrameMetrics(openedAt: openedAt)
    }

    func invalidate(_ addresses: Set<ColumnAddress>,documentRevision: UInt64) {
        for address in addresses { requiredRevision[address] = max(requiredRevision[address,default: 0],documentRevision) }
    }

    func install(_ packets: [TerrainPacket],documentRevision: UInt64) throws -> UInt64? {
        guard !stopped else { return nil }
        let visible = packets.filter { retained.contains($0.address) }
        guard visible.allSatisfy({ documentRevision >= requiredRevision[$0.address,default: 0] && documentRevision >= installedRevision[$0.address,default: 0] }) else { return nil }
        let added = visible.reduce(0) { $0+$1.byteCount }
        guard bytes+added <= byteLimit else { throw WorldError.invalid("Terrain replacement exceeds the GPU budget; reduce the detailed radius") }
        func buffer<T>(_ quads: [T]) throws -> (any MTLBuffer,Int)? {
            if quads.isEmpty { return nil }
            guard let buffer = quads.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!,length: $0.count,options: .storageModeShared) }) else { throw WorldError.invalid("Metal geometry allocation failed") }
            return (buffer,quads.count)
        }
        var replacements: [ColumnAddress: Geometry] = [:]
        for packet in visible {
            let margin = packet.objects.reduce(modelMargin) { margin,quad in
                quad.points.reduce(margin) { value,p in max(value,-p.x,-p.z,p.x-16,p.z-16) }
            }
            replacements[packet.address] = try Geometry(opaque: buffer(packet.opaque),translucent: buffer(packet.translucent),
                objects: buffer(packet.objects),margin: margin,bytes: packet.byteCount,minimumY: packet.minimumY,maximumY: packet.maximumY,level: packet.level)
        }
        for (address,replacement) in replacements {
            bytes += replacement.bytes-(geometry[address]?.bytes ?? 0)
            geometry[address] = replacement; installedRevision[address] = documentRevision
        }
        return demandRevision
    }

    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) -> Set<ColumnAddress> {
        guard revision >= demandRevision else { return Set(geometry.keys) }
        demandRevision = revision; retained = addresses
        for address in Array(geometry.keys) where !addresses.contains(address) {
            bytes -= geometry.removeValue(forKey: address)!.bytes
            installedRevision[address] = nil
        }
        return Set(geometry.keys.filter { installedRevision[$0,default: 0] >= requiredRevision[$0,default: 0] })
    }

    func capture(to path: URL) {
        guard !stopped else { return }
        captureURL = path
    }

    func finish() async {
        stopped = true
        if captureURL != nil {
            captureError = "Requested frame capture was not submitted"
            captureURL = nil
        }
        if freeSlots.count < uniforms.count || captureInFlight || modelInFlight > 0 {
            await withCheckedContinuation { finishWaiters.append($0) }
        }
    }

    func setModel(_ value: SelectionModel?,revision: UInt64) {
        guard revision >= modelRevision else { return }
        modelRevision = revision
        guard let value else { model = nil; return }
        func buffer(_ vertices: [PreviewVertex]) -> (buffer: any MTLBuffer,count: Int)? {
            guard !vertices.isEmpty else { return nil }
            return vertices.withUnsafeBytes { bytes in device.makeBuffer(bytes: bytes.baseAddress!,length: bytes.count,options: .storageModeShared) }.map { ($0,vertices.count) }
        }
        model = (buffer(value.opaque),buffer(value.translucent))
    }

    func drawModel(_ frame: ModelFrame,completion: (@Sendable () -> Void)? = nil) {
        guard !stopped,modelInFlight < 2,let command = queue.makeCommandBuffer() else { completion?(); return }
        let width = frame.texture.width,height = frame.texture.height
        if modelDepth?.width != width || modelDepth?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float,width: width,height: height,mipmapped: false)
            descriptor.storageMode = .private; descriptor.usage = .renderTarget
            modelDepth = device.makeTexture(descriptor: descriptor)
        }
        guard let depth = modelDepth else { completion?(); return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = frame.texture
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.57,0.77,0.86,1)
        pass.depthAttachment.texture = depth; pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare; pass.depthAttachment.clearDepth = 0
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { completion?(); return }
        let forward = simd_normalize(frame.center-frame.eye),sy = 1/CameraSnapshot.tangent
        let right = simd_normalize(simd_cross(forward,SIMD3<Float>(0,1,0))),up = simd_cross(right,forward)
        var camera = CameraFrame(right: SIMD4(right,0),up: SIMD4(up,0),forward: SIMD4(forward,0),projection: SIMD4(sy/max(0.01,frame.aspect),sy,0.05,0),clip: .zero)
        var origin = SIMD4(-frame.eye,0)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&camera,length: MemoryLayout<CameraFrame>.stride,index: 1)
        encoder.setVertexBytes(&origin,length: 16,index: 2)
        encoder.setFragmentTexture(texture,index: 0); encoder.setFragmentTexture(objectTexture,index: 1)
        for (part,blend) in [(model?.opaque,false),(model?.translucent,true)] {
            guard let part else { continue }
            encoder.setRenderPipelineState(blend ? modelBlendPipeline : modelPipeline)
            encoder.setDepthStencilState(blend ? depthRead : depthWrite)
            encoder.setVertexBuffer(part.buffer,offset: 0,index: 0)
            encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: part.count)
        }
        encoder.endEncoding()
        modelInFlight += 1
        command.addCompletedHandler { [weak self] _ in
            completion?()
            Task { await self?.modelCompleted() }
        }
        if let drawable = frame.drawable { command.present(drawable) }
        command.commit()
    }

    private func modelCompleted() {
        modelInFlight -= 1
        resumeFinishWaiters()
    }

    private func resumeFinishWaiters() {
        guard stopped,freeSlots.count == uniforms.count,!captureInFlight,modelInFlight == 0 else { return }
        let waiters = finishWaiters
        finishWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func setPreview(_ geometry: PreviewGeometry?,revision: UInt64) {
        guard revision >= previewRevision else { return }
        previewRevision = revision; previewGeometry = nil
        guard let geometry,!geometry.vertices.isEmpty,geometry.vertices.count <= 786_432 else { return }
        let buffer = geometry.vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!,length: $0.count,options: .storageModeShared) }
        if let buffer { previewGeometry = (buffer,geometry.vertices.count,geometry.origin) }
    }

    func draw(_ submission: DrawableFrame) {
        let drawable = submission.drawable, camera = submission.camera
        guard !stopped, let slot = freeSlots.popLast() else { return }
        let start = CACurrentMediaTime()
        let width = drawable.texture.width, height = drawable.texture.height
        viewportPixels = [width,height]
        if depth?.width != width || depth?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float,width: width,height: height,mipmapped: false)
            descriptor.storageMode = .private; descriptor.usage = .renderTarget
            depth = device.makeTexture(descriptor: descriptor)
        }
        guard let depth, let command = queue.makeCommandBuffer() else { freeSlots.append(slot); return }
        let sy = 1/CameraSnapshot.tangent
        var frame = CameraFrame(right: SIMD4(camera.right,0),up: SIMD4(camera.up,0),forward: SIMD4(camera.forward,0),projection: SIMD4(sy/camera.aspect,sy,0.1,submission.view.shaderFlags),clip: submission.clip,clip2: submission.clip2)
        withUnsafeBytes(of: &frame) { uniforms[slot].contents().copyMemory(from: $0.baseAddress!,byteCount: $0.count) }
        var animated = animationBase
        if submission.view.animatedTextures {
            for animation in animations { animated[animation.base] = animation.sample(at: start-animationStart) }
        }
        animated.withUnsafeBytes { animationBuffers[slot].contents().copyMemory(from: $0.baseAddress!,byteCount: $0.count) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.57,0.77,0.86,1)
        pass.depthAttachment.texture = depth; pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare; pass.depthAttachment.clearDepth = 0
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { freeSlots.append(slot); return }
        encoder.setCullMode(.none)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBuffer(uniforms[slot],offset: 0,index: 1)
        encoder.setFragmentTexture(texture,index: 0)
        encoder.setFragmentBuffer(animationBuffers[slot],offset: 0,index: 0)
        encoder.setVertexBuffer(models,offset: 0,index: 3)
        func distance(_ address: ColumnAddress) -> Double {
            let dx = Double(address.x*16+8)-camera.position.x, dz = Double(address.z*16+8)-camera.position.z
            return dx*dx+dz*dz
        }
        let ordered = geometry.keys.filter { address in
            let part = geometry[address]!
            return part.bytes > 0 && camera.intersects(address,minimumY: part.minimumY,maximumY: part.maximumY,margin: part.margin)
        }.sorted { distance($0) < distance($1) }
        for stage in 0..<3 {
            let transparent = stage == 2
            encoder.setCullMode(stage == 0 ? .back : .none)
            encoder.setFragmentTexture(stage == 1 ? objectTexture : texture,index: 0)
            encoder.setRenderPipelineState(stage == 1 ? objectPipeline : transparent ? waterPipeline : opaquePipeline)
            encoder.setDepthStencilState(transparent ? depthRead : depthWrite)
            for address in transparent ? Array(ordered.reversed()) : ordered {
                guard let part = stage == 1 ? geometry[address]?.objects : transparent ? geometry[address]?.translucent : geometry[address]?.opaque else { continue }
                var origin = SIMD4<Float>(Float(Double(address.x*16)-camera.position.x),Float(-camera.position.y),Float(Double(address.z*16)-camera.position.z),0)
                encoder.setVertexBytes(&origin,length: 16,index: 2)
                encoder.setVertexBuffer(part.buffer,offset: 0,index: 0)
                encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: part.count*6)
            }
        }
        if let previewGeometry,submission.selection?.preview == true {
            encoder.setRenderPipelineState(previewPipeline); encoder.setDepthStencilState(depthRead); encoder.setCullMode(.none)
            encoder.setVertexBuffer(previewGeometry.buffer,offset: 0,index: 0)
            var origin = SIMD4(SIMD3<Float>(previewGeometry.origin.vector-camera.position),0)
            encoder.setVertexBytes(&origin,length: 16,index: 2)
            encoder.setFragmentTexture(texture,index: 0); encoder.setFragmentTexture(objectTexture,index: 1)
            encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: previewGeometry.count)
        }
        if let overlay = submission.selection {
            encoder.setCullMode(.none)
            var box = SelectionUniforms(overlay,camera: camera.position)
            encoder.setRenderPipelineState(selectionPipeline)
            encoder.setDepthStencilState(depthRead)
            if overlay.preview && previewGeometry == nil {
                box.lower.w = 1
                encoder.setVertexBytes(&box,length: MemoryLayout<SelectionUniforms>.stride,index: 0)
                encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 36)
            }
            box.lower.w = 0; box.color.w = 1
            encoder.setDepthStencilState(selectionDepth)
            encoder.setVertexBytes(&box,length: MemoryLayout<SelectionUniforms>.stride,index: 0)
            encoder.drawPrimitives(type: .line,vertexStart: 0,vertexCount: 24)
        }
        let chosen = submission.selection.map { OutlineBox($0.selection) }
        let outlines = [(submission.bounds.map { OutlineBox($0) },SIMD4<Float>(0.3,0.62,0.95,1)),(submission.pending.map { OutlineBox($0) },SIMD4<Float>(1,0.85,0.12,0.6)),
                        (submission.hover,SIMD4<Float>(1,1,1,0.9))]
        for case let (box?,color) in outlines where box != chosen {
            var outline = SelectionUniforms(box: box,camera: camera.position,color: color)
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(selectionPipeline)
            encoder.setDepthStencilState(selectionDepth)
            encoder.setVertexBytes(&outline,length: MemoryLayout<SelectionUniforms>.stride,index: 0)
            encoder.drawPrimitives(type: .line,vertexStart: 0,vertexCount: 24)
        }
        if let guides = submission.guides {
            let points = guides.vertices(camera: camera.position)
            if !points.isEmpty,points.count*MemoryLayout<SIMD4<Float>>.stride <= guideBuffers[slot].length {
                points.withUnsafeBytes { guideBuffers[slot].contents().copyMemory(from: $0.baseAddress!,byteCount: $0.count) }
                encoder.setCullMode(.none)
                encoder.setRenderPipelineState(guidePipeline)
                encoder.setDepthStencilState(depthRead)
                encoder.setVertexBuffer(guideBuffers[slot],offset: 0,index: 0)
                encoder.drawPrimitives(type: .line,vertexStart: 0,vertexCount: points.count)
            }
        }
        encoder.endEncoding()
        var capture: FrameCapture?
        if let path = captureURL, !captureInFlight, !ordered.isEmpty {
            let stride = ((width*4+255)/256)*256
            if let buffer = device.makeBuffer(length: stride*height,options: .storageModeShared), let blit = command.makeBlitCommandEncoder() {
                blit.copy(from: drawable.texture,sourceSlice: 0,sourceLevel: 0,sourceOrigin: MTLOrigin(),sourceSize: MTLSize(width: width,height: height,depth: 1),to: buffer,destinationOffset: 0,destinationBytesPerRow: stride,destinationBytesPerImage: stride*height)
                blit.endEncoding()
                capture = FrameCapture(buffer: buffer,width: width,height: height,stride: stride,path: path)
                captureInFlight = true; captureURL = nil
            } else {
                captureError = "Unable to allocate frame capture"
                captureURL = nil
            }
        }
        let terrain = !ordered.isEmpty, inputAt = camera.inputAt, captured = capture
        drawable.addPresentedHandler { [weak self] shown in
            let time = shown.presentedTime
            Task { await self?.presented(at: time,terrain: terrain,inputAt: inputAt) }
        }
        command.addCompletedHandler { [weak self] completed in
            let gpu = completed.gpuEndTime-completed.gpuStartTime
            let error = completed.error?.localizedDescription
            Task { await self?.completed(slot: slot,gpu: gpu,capture: captured,error: error) }
        }
        command.present(drawable); command.commit()
        if metrics.cpu.count < 20000 { metrics.cpu.append((CACurrentMediaTime()-start)*1000) }
    }

    private func presented(at time: Double, terrain: Bool, inputAt: Double?) { metrics.presented(at: time,terrain: terrain,inputAt: inputAt) }
    private func completed(slot: Int, gpu: Double, capture: FrameCapture?, error: String?) async {
        freeSlots.append(slot)
        if gpu > 0, metrics.gpu.count < 20000 { metrics.gpu.append(gpu*1000) }
        if let error { captureError = error }
        if let capture {
            do { try await captureWriter.run { try capture.save() } }
            catch { captureError = error.localizedDescription }
            captureInFlight = false
        }
        resumeFinishWaiters()
    }

    func report() -> Data {
        var report = metrics.report()
        report["document_revision"] = installedRevision.values.max() ?? 0
        report["pending_replacements"] = geometry.keys.filter { installedRevision[$0,default: 0] < requiredRevision[$0,default: 0] }.count
        report["gpu_object_atlas_bytes"] = objectTexture.allocatedSize
        report["object_quads"] = geometry.values.reduce(0) { $0+($1.objects?.count ?? 0) }
        report["gpu_model_bytes"] = models.length
        report["resident_lod_columns"] = Dictionary(grouping: geometry.values,by: { String($0.level) }).mapValues(\.count)
        report["gpu_geometry_bytes"] = bytes; report["resident_columns"] = geometry.count
        report["physical_memory_bytes"] = ProcessInfo.processInfo.physicalMemory
        report["recommended_gpu_working_set_bytes"] = device.recommendedMaxWorkingSetSize
        report["viewport_pixels"] = viewportPixels
        report["gpu_in_flight"] = uniforms.count-freeSlots.count
        report["capture_pending"] = captureInFlight || captureURL != nil
        report["gpu_device"] = device.name; report["capture_or_gpu_error"] = captureError as Any? ?? NSNull()
        return (try? JSONSerialization.data(withJSONObject: report,options: [.prettyPrinted,.sortedKeys])) ?? Data()
    }
}
