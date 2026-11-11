import Assets
import Meshing
import Metal
import WorldModel
import XCTest

@testable import Rendering

final class AtmosphereReuseTests: XCTestCase {
    func testUsedLightmapMatchesFreshCalculationAcrossEverySlotAndEditorTransition() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let library = try device.makeDefaultLibrary(bundle: RenderingResources.bundle)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let source = """
            #include <metal_stdlib>
            using namespace metal;
            struct CopyVertex { float4 position [[position]]; float4 color; float size [[point_size]]; };
            vertex CopyVertex copyVertex(uint id [[vertex_id]],constant float4 *lightmap [[buffer(5)]]) {
                return {float4((float(id & 15)+0.5)/8-1,1-(float(id >> 4)+0.5)/8,0,1),lightmap[id],1};
            }
            fragment float4 copyFragment(CopyVertex in [[stage_in]]) { return in.color; }
            """
        let copy = try device.makeLibrary(source: source, options: nil)
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.vertexFunction = copy.makeFunction(name: "copyVertex")
        pipeline.fragmentFunction = copy.makeFunction(name: "copyFragment")
        pipeline.colorAttachments[0].pixelFormat = .rgba32Float
        let state = try device.makeRenderPipelineState(descriptor: pipeline)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 16, height: 16, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(8, 80, 8), forward: SIMD3(0, 0, -1), aspect: 1, inputAt: nil)
        for modern in [false, true] {
            var resources = AtmosphereResources()
            resources.modernLightmap = modern
            resources.textures[.clouds] = EnvironmentImage(width: 1, height: 1, pixels: [255, 255, 255, 255])
            resources.biomes["minecraft:desert"] = BiomeAtmosphere(
                temperature: 2, precipitation: false,
                attributes: ["sky_light_factor": SIMD4(repeating: 0.3), "fog_color": SIMD4(0.8, 0.6, 0.3, 1)])
            let atmosphere = try AtmosphereRenderer(device: device, library: library, resources: resources)
            let modes: [(String, Int?, Bool, Float, Bool, String?)] = [
                ("", nil, false, 0.5, false, nil),
                ("minecraft:overworld", 6000, true, 0.5, false, nil),
                ("", nil, false, 0.5, false, nil),
                ("minecraft:overworld", 6000, true, 0.5, false, nil),
                ("minecraft:overworld", 6000, true, 0, false, nil),
                ("minecraft:overworld", 6000, true, 1, false, nil),
                ("minecraft:overworld", 18000, true, 0.5, true, nil),
                ("", nil, false, 0.5, false, nil),
                ("minecraft:overworld", 18000, true, 0.5, true, nil),
                ("minecraft:the_nether", 18000, true, 0.5, true, nil),
                ("minecraft:the_end", 18000, true, 0.5, true, nil),
                ("mod:unknown", 6000, true, 0.5, false, nil),
                ("", nil, true, 0.5, false, nil),
                ("minecraft:overworld", nil, false, 0.5, false, nil),
                ("minecraft:overworld", nil, true, 0.5, false, nil),
                ("minecraft:overworld", 6000, true, 0.5, false, nil),
                ("minecraft:overworld", 6000, true, 0.5, false, "minecraft:desert"),
            ]
            for (dimension, time, saved, brightness, raining, biome) in modes {
                var frame = DrawableFrame(texture: texture, camera: camera)
                frame.dimensionID = dimension
                frame.biome = biome
                frame.view.dayTime = time
                frame.view.savedLighting = saved
                frame.view.brightness = brightness
                frame.worldEnvironment = WorldEnvironment(time: 18000, raining: raining, thundering: raining)
                let expected = AtmosphereState(
                    resources: resources, dimension: dimension, biome: biome, time: time ?? 18000,
                    world: frame.worldEnvironment, weather: frame.view.isWorldLighting)
                for slot in 0..<RenderingResources.frameSlots {
                    let actual = atmosphere.prepare(frame, slot: slot, elapsed: 0)
                    if !dimension.isEmpty || frame.view.isWorldLighting || saved {
                        XCTAssertEqual(actual.sky, expected.sky)
                        XCTAssertEqual(actual.fog, expected.fog)
                        XCTAssertEqual(actual.rain, expected.rain)
                        XCTAssertEqual(actual.dimension.sky, expected.dimension.sky)
                    } else {
                        XCTAssertEqual(atmosphere.cloudCellCount, 0)
                    }
                    guard saved || frame.view.isWorldLighting else { continue }
                    let command = try XCTUnwrap(queue.makeCommandBuffer())
                    let pass = MTLRenderPassDescriptor()
                    pass.colorAttachments[0].texture = texture
                    pass.colorAttachments[0].loadAction = .clear
                    pass.colorAttachments[0].storeAction = .store
                    let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
                    encoder.setRenderPipelineState(state)
                    atmosphere.bind(encoder, slot: slot)
                    encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 256)
                    encoder.endEncoding()
                    command.commit()
                    command.waitUntilCompleted()
                    XCTAssertNil(command.error)
                    var pixels = [SIMD4<Float>](repeating: .zero, count: 256)
                    pixels.withUnsafeMutableBytes {
                        texture.getBytes(
                            $0.baseAddress!, bytesPerRow: 16 * MemoryLayout<SIMD4<Float>>.stride,
                            from: MTLRegionMake2D(0, 0, 16, 16), mipmapLevel: 0)
                    }
                    XCTAssertEqual(
                        pixels, expected.lightmap(brightness: brightness), "modern \(modern), \(dimension), time \(String(describing: time)), slot \(slot)")
                }
            }
        }
    }
}
