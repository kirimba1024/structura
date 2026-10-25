import RenderStyle
import Assets
import Foundation
import Meshing
import Metal
import WorldModel

private struct AtmosphereUniforms {
    var sky: SIMD4<Float>
    var horizon: SIMD4<Float>
    var cloudColor: SIMD4<Float>
    var celestial: SIMD4<Float>
    var weather: SIMD4<Float>
    var cloudOrigin: SIMD4<Float>
    var cloudGrid: SIMD4<Float>
    var sunrise: SIMD4<Float>
    var camera: SIMD4<Float>
}

final class AtmosphereRenderer: @unchecked Sendable {
    private struct Key: Equatable {
        let dimension: String
        let biome: String?
        let time: Int
        let world: WorldEnvironment?
        let weather: Bool
    }
    private let resources: AtmosphereResources
    private let skyPipeline: any MTLRenderPipelineState
    private let starsPipeline: any MTLRenderPipelineState
    private let celestialPipeline: any MTLRenderPipelineState
    private let cloudPipeline: any MTLRenderPipelineState
    private let cloudDepthPipeline: any MTLRenderPipelineState
    private let weatherPipeline: any MTLRenderPipelineState
    private let textures: [SkyTexture: any MTLTexture]
    private let cloudCells: any MTLTexture
    private let stars: any MTLBuffer
    private let starCount: Int
    private let uniforms: [any MTLBuffer]
    private let lightmaps: [any MTLBuffer]
    private var key: Key?
    private var state: AtmosphereState?
    private lazy var editorState = AtmosphereState(resources: resources,dimension: "",biome: nil,time: 6000,world: nil,weather: false)
    private var brightness: Float?
    private var lightmap: [SIMD4<Float>] = []
    private var updatedSlots: Set<Int> = []
    private var skyEnabled = false
    private var cloudsEnabled = false
    private var weatherEnabled = false

    init(device: any MTLDevice, library: any MTLLibrary, resources: AtmosphereResources) throws {
        self.resources = resources
        func pipeline(_ vertex: String, _ fragment: String, blend: Bool = false, additive: Bool = false, depthOnly: Bool = false) throws
            -> any MTLRenderPipelineState
        {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            descriptor.depthAttachmentPixelFormat = .depth32Float
            if depthOnly { descriptor.colorAttachments[0].writeMask = [] }
            if blend {
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                descriptor.colorAttachments[0].destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
                descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        skyPipeline = try pipeline("skyVertex", "skyFragment")
        starsPipeline = try pipeline("starVertex", "starFragment", blend: true, additive: true)
        celestialPipeline = try pipeline("celestialVertex", "celestialFragment", blend: true, additive: true)
        cloudPipeline = try pipeline("cloudVertex", "cloudFragment", blend: true)
        cloudDepthPipeline = try pipeline("cloudVertex", "cloudFragment", depthOnly: true)
        weatherPipeline = try pipeline("weatherVertex", "weatherFragment", blend: true)
        var textures: [SkyTexture: any MTLTexture] = [:]
        for kind in SkyTexture.allCases {
            let image = resources.textures[kind]
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm_srgb, width: image?.width ?? 1, height: image?.height ?? 1, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else { throw WorldError.invalid("Metal environment texture allocation failed") }
            let pixels = image?.pixels ?? [0, 0, 0, 0]
            pixels.withUnsafeBytes {
                texture.replace(
                    region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: texture.width * 4)
            }
            textures[kind] = texture
        }
        self.textures = textures
        let clouds = resources.textures[.clouds]
        let width = clouds?.width ?? 1
        let height = clouds?.height ?? 1
        let cloudDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Uint, width: width, height: height, mipmapped: false)
        cloudDescriptor.storageMode = .shared
        cloudDescriptor.usage = .shaderRead
        guard let cloudCells = device.makeTexture(descriptor: cloudDescriptor) else { throw WorldError.invalid("Metal cloud cells allocation failed") }
        func occupied(_ x: Int, _ z: Int) -> Bool {
            guard let clouds else { return false }
            return clouds.pixels[((x + width) % width + (z + height) % height * width) * 4 + 3] >= 10
        }
        var cells = [UInt8](repeating: 0, count: width * height)
        for z in 0..<height {
            for x in 0..<width where occupied(x, z) {
                cells[x + z * width] =
                    1 | (occupied(x - 1, z) ? 0 : 2) | (occupied(x + 1, z) ? 0 : 4) | (occupied(x, z - 1) ? 0 : 8) | (occupied(x, z + 1) ? 0 : 16)
            }
        }
        cells.withUnsafeBytes {
            cloudCells.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width)
        }
        self.cloudCells = cloudCells
        let starVertices = SkyGeometry.stars()
        guard let stars = starVertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else {
            throw WorldError.invalid("Metal stars allocation failed")
        }
        self.stars = stars
        starCount = starVertices.count
        uniforms = try (0..<Int(RenderFrameSlots)).map { _ in
            guard let buffer = device.makeBuffer(length: MemoryLayout<AtmosphereUniforms>.stride, options: .storageModeShared) else {
                throw WorldError.invalid("Metal sky uniforms allocation failed")
            }
            return buffer
        }
        lightmaps = try (0..<Int(RenderFrameSlots)).map { _ in
            guard let buffer = device.makeBuffer(length: 256 * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared) else {
                throw WorldError.invalid("Metal lightmap allocation failed")
            }
            return buffer
        }
    }

    func prepare(_ submission: DrawableFrame, slot: Int, elapsed: Double) -> AtmosphereState {
        if submission.dimensionID.isEmpty,!submission.view.isWorldLighting,submission.view.savedLighting != true {
            skyEnabled = false; cloudsEnabled = false; weatherEnabled = false
            return editorState
        }
        let key = Key(
            dimension: submission.dimensionID, biome: submission.biome, time: submission.view.dayTime ?? submission.worldEnvironment?.dayTime ?? 6000,
            world: submission.view.effectiveWeather.environment(submission.worldEnvironment), weather: submission.view.isWorldLighting)
        if self.key != key || state == nil {
            self.key = key
            state = AtmosphereState(resources: resources, dimension: key.dimension, biome: key.biome, time: key.time, world: key.world, weather: key.weather)
            brightness = nil
        }
        let state = state!
        let camera = submission.camera
        let brightness = submission.view.brightness ?? 0.5
        if (submission.view.savedLighting == true || submission.view.isWorldLighting),self.brightness != brightness {
            lightmap = state.lightmap(brightness: brightness)
            self.brightness = brightness
            updatedSlots.removeAll(keepingCapacity: true)
        }
        if !lightmap.isEmpty,updatedSlots.insert(slot).inserted {
            lightmap.withUnsafeBytes { lightmaps[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
        skyEnabled = submission.view.isWorldLighting && !submission.dimensionID.isEmpty && camera.orthographicSpan == nil && submission.fog.w <= 0
        cloudsEnabled = skyEnabled && state.dimension.cloudHeight != nil && submission.view.clouds != false && resources.textures[.clouds] != nil
        weatherEnabled = skyEnabled && state.rain > 0 && (resources.textures[.rain] != nil || resources.textures[.snow] != nil)
        let elapsed = submission.time ?? elapsed
        let drift = Double(submission.worldEnvironment?.time ?? 0) * 0.03 + elapsed * 0.6
        let cx = (camera.position.x + drift) / 12
        let cz = camera.position.z / 12
        func wrapped(_ value: Double, _ period: Int) -> Float {
            Float((value.truncatingRemainder(dividingBy: Double(period)) + Double(period)).truncatingRemainder(dividingBy: Double(period)))
        }
        var frame = AtmosphereUniforms(
            sky: SIMD4(state.sky, Float(state.dimension.sky.rawValue)), horizon: SIMD4(state.fog, Float(submission.worldEnvironment?.moonPhase ?? 0)),
            cloudColor: state.cloud, celestial: SIMD4(state.sunAngle, state.moonAngle, state.starAngle, state.stars),
            weather: SIMD4(state.rain, Float(elapsed.truncatingRemainder(dividingBy: 4096)), Float(camera.position.y), 10),
            cloudOrigin: SIMD4(
                -Float(cx - floor(cx)) * 12, Float(Double(state.dimension.cloudHeight ?? 192) - camera.position.y), -Float(cz - floor(cz)) * 12,
                cloudsEnabled ? 1 : 0),
            cloudGrid: SIMD4(wrapped(floor(cx), cloudCells.width), wrapped(floor(cz), cloudCells.height), 64, 12), sunrise: state.sunrise,
            camera: SIMD4(wrapped(camera.position.x, 8192), Float(camera.position.y), wrapped(camera.position.z, 8192), skyEnabled ? 1 : 0))
        withUnsafeBytes(of: &frame) { uniforms[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        return state
    }

    func bind(_ encoder: any MTLRenderCommandEncoder, slot: Int) {
        encoder.setVertexBuffer(uniforms[slot], offset: 0, index: 6)
        encoder.setFragmentBuffer(uniforms[slot], offset: 0, index: 6)
        encoder.setVertexBuffer(lightmaps[slot], offset: 0, index: 5)
    }

    func drawSky(_ encoder: any MTLRenderCommandEncoder, slot: Int, depthRead: any MTLDepthStencilState, depthWrite: any MTLDepthStencilState) {
        guard skyEnabled, let state else { return }
        encoder.setCullMode(.none)
        encoder.setDepthStencilState(depthRead)
        encoder.setRenderPipelineState(skyPipeline)
        encoder.setFragmentTexture(textures[.end], index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if state.stars > 0 {
            encoder.setRenderPipelineState(starsPipeline)
            encoder.setVertexBuffer(stars, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: starCount)
        }
        if state.dimension.sky == .overworld {
            encoder.setRenderPipelineState(celestialPipeline)
            encoder.setFragmentTexture(textures[.sun], index: 3)
            encoder.setFragmentTexture(textures[SkyTexture(rawValue: Int((key?.world?.moonPhase ?? 0) + 1))!], index: 4)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 2)
        }
    }

    var cloudCellCount: Int { cloudsEnabled ? 129*129 : 0 }

    func drawClouds(_ encoder: any MTLRenderCommandEncoder,depthRead: any MTLDepthStencilState,depthWrite: any MTLDepthStencilState) {
        guard cloudsEnabled else { return }
        encoder.setVertexTexture(cloudCells, index: 0)
        encoder.setVertexTexture(textures[.clouds], index: 1)
        encoder.setDepthStencilState(depthWrite)
        encoder.setRenderPipelineState(cloudDepthPipeline)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: 129 * 129)
        encoder.setDepthStencilState(depthRead)
        encoder.setRenderPipelineState(cloudPipeline)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: 129 * 129)
    }

    func beginWeather(_ encoder: any MTLRenderCommandEncoder, depth: any MTLDepthStencilState) -> Bool {
        guard weatherEnabled else { return false }
        encoder.setCullMode(.none)
        encoder.setDepthStencilState(depth)
        encoder.setRenderPipelineState(weatherPipeline)
        encoder.setFragmentTexture(textures[.rain], index: 3)
        encoder.setFragmentTexture(textures[.snow], index: 4)
        return true
    }
}
