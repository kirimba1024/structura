import Assets
import Meshing
import Metal
import Rendering
import WorldModel
import XCTest

@MainActor final class WorldLightingStabilityTests: XCTestCase {
    func testLavaKeepsItsOwnBrightnessAtNightWithAndWithoutSavedLight() async throws {
        let scene = try LightingStabilityScene()
        for saved in [false,true] {
            try await scene.install(lava: true,saved: saved)
            for reference in [false,true] { for phase in [0,1] {
                let day = try await scene.render(0,reference: reference,phase: phase),night = try await scene.render(1,reference: reference,phase: phase)
                XCTAssertEqual(day,night)
                XCTAssertGreaterThan(Int(night[0]),200)
            } }
        }
        try await scene.install(lava: false,saved: true)
        let day = try await scene.render(0),night = try await scene.render(1)
        XCTAssertGreaterThan(Int(day[0]),Int(night[0])+40)
        await scene.renderer.finish()
    }

    func testIncompleteLightWarningDoesNotChangeHealthyFaces() async throws {
        let scene = try LightingStabilityScene()
        try await scene.install(lava: false,saved: true,blockLight: true)
        let ready = try await scene.render(1)
        try await scene.install(lava: false,saved: true,blockLight: true,incomplete: true)
        let incomplete = try await scene.render(1)
        XCTAssertEqual(ready,incomplete)
        await scene.renderer.finish()
    }

    func testUnavailableSavedLightUsesEditorLightingAcrossTimesAndTerrainPaths() async throws {
        let scene = try LightingStabilityScene()
        try await scene.install(lava: false,saved: false)
        for reference in [false,true] {
            let editor = try await scene.render(0,reference: reference,editor: true)
            for time in [0,1] {
                let fallback = try await scene.render(time,reference: reference)
                XCTAssertEqual(fallback,editor)
            }
        }
        await scene.renderer.finish()
    }

    func testUnknownDimensionFallsBackToEditorWhileExplicitTimePreviewStillDims() async throws {
        let scene = try LightingStabilityScene(),dimension = "example:unknown_dimension"
        for saved in [false,true] {
            try await scene.install(lava: false,saved: saved)
            for reference in [false,true] {
                let editor = try await scene.render(0,reference: reference,editor: true,dimension: dimension)
                for time in [0,1] {
                    let fallback = try await scene.render(time,reference: reference,dimension: dimension)
                    XCTAssertEqual(fallback,editor)
                }
            }
        }
        let day = try await scene.render(0,dimension: dimension,savedLighting: false)
        let night = try await scene.render(1,dimension: dimension,savedLighting: false)
        XCTAssertLessThan(night[0],day[0])
        await scene.renderer.finish()
    }
}

@MainActor private final class LightingStabilityScene {
    let renderer: MetalRenderer
    private let texture: any MTLTexture
    private let frames: [DrawableFrame]

    init() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [
            TexturePixels(name: "lava_still",rgba: Array(repeating: [UInt8(245),130,35,255],count: 256).flatMap { $0 }),
            TexturePixels(name: "stone",rgba: Array(repeating: [UInt8(220),220,220,255],count: 256).flatMap { $0 }),
            TexturePixels(name: "lava_still_frame1",rgba: Array(repeating: [UInt8(245),130,35,255],count: 256).flatMap { $0 })
        ],layers: ["lava_still":0,"stone":1],animations: [TextureAnimation(base: 0,frames: [0,2],durations: [1,1],interpolate: true)])
        renderer = try MetalRenderer(device: device,materials: materials,openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: 128,height: 128,mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = [.renderTarget,.shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        texture = target
        frames = [6000,18000].flatMap { time in [false,true].flatMap { reference in [0,1].map { phase in
            let camera = CameraSnapshot(position: SIMD3(0.5,0.5,-3),forward: SIMD3(0,0,1),aspect: 1,inputAt: nil,orthographicSpan: 2)
            var frame = DrawableFrame(texture: target,camera: camera)
            frame.dimensionID = "minecraft:overworld"
            frame.view.dayTime = time; frame.view.savedLighting = true; frame.referenceTerrain = reference
            frame.view.animatedTextures = true; frame.view.clouds = false; frame.view.distanceFog = false
            frame.time = phase == 0 ? 0 : 0.075
            return frame
        } } }
    }

    func install(lava: Bool,saved: Bool,blockLight: Bool = false,incomplete: Bool = false) async throws {
        let address = ColumnAddress(x: 0,z: 0)
        _ = await renderer.retain([address],revision: 1)
        let light: UInt32? = saved ? blockLight ? 0x0f0f0f0f : 0xf0f0f0f0 : nil
        var packet = TerrainPacket(address: address,opaque: [
            TerrainQuad(position: 2048 << 8,surface: (lava ? 0 : 1) | 4 << 16,tint: .max,shape: 0,light: light),
            TerrainQuad(position: 1 | 2048 << 8,surface: 1 | 4 << 16,tint: .max,shape: 0)
        ],translucent: [],minimumY: 0,maximumY: 1,sourceFingerprint: 0,approximateStates: [])
        if incomplete { packet.issues.insert(TerrainPacket.missingSavedLightIssue) }
        _ = try await renderer.install(packet)
    }

    func render(_ time: Int,reference: Bool = false,phase: Int = 0,editor: Bool = false,dimension: String? = nil,savedLighting: Bool? = nil) async throws -> [UInt8] {
        var requested = frames[time*4+(reference ? 2 : 0)+phase]
        if let dimension { requested.dimensionID = dimension }
        if let savedLighting { requested.view.savedLighting = savedLighting }
        if editor { requested.view.dayTime = nil; requested.view.savedLighting = false }
        let frame = requested
        let error: String? = await withCheckedContinuation { done in
            Task { await renderer.draw(frame) { _,error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var pixel = [UInt8](repeating: 0,count: 4)
        texture.getBytes(&pixel,bytesPerRow: 4,from: MTLRegionMake2D(64,64,1,1),mipmapLevel: 0)
        return [pixel[2],pixel[1],pixel[0],pixel[3]]
    }
}
