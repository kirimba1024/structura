import Analysis
import Assets
import Formats
import Meshing
import Metal
import RenderStyle
import Streaming
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Rendering
@testable import Shell

@MainActor final class ExperienceOrbRenderingTests: XCTestCase {
    func testColorBuffersAreOnlyAllocatedForColorProgramsAndKeepPausedAndStillColors() throws {
        let materials = try TestResources.java1211Materials()
        XCTAssertEqual(ModelPlayback.clips(entity: entity(), animationReady: true, reduceMotion: false, models: materials.objects), [.still, .idle])
        XCTAssertEqual(ModelPlayback.clips(entity: entity(), animationReady: true, reduceMotion: true, models: materials.objects), [.still])
        let mesh = try SurfaceMesh.build(entity: entity(), materials: materials)
        let motion = try XCTUnwrap(mesh.faces.first?.motion)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let plain = EntityPartMotion(joints: [], billboard: .init(mode: .center, yaw: 0, pitch: 0))
        let without = try XCTUnwrap(EntityMotionBuffers.prepare([plain], slots: 3, device: device))
        XCTAssertNil(without.colors)
        let buffers = try XCTUnwrap(EntityMotionBuffers.prepare([plain, motion], slots: 3, device: device))
        let colors = try XCTUnwrap(buffers.colors)
        XCTAssertEqual(colors.count, 3)
        for slot in 0..<3 {
            buffers.sample(slot: slot, at: 0.2625)
            XCTAssertEqual(colors[slot].contents().assumingMemoryBound(to: UInt32.self)[0], 0)
            let paused = colors[slot].contents().assumingMemoryBound(to: UInt32.self)[1]
            buffers.sample(slot: slot, at: 500, clipTime: 0.2625)
            XCTAssertEqual(colors[slot].contents().assumingMemoryBound(to: UInt32.self)[1], paused)
            buffers.sample(slot: slot, at: 500, enabled: false)
            XCTAssertEqual(colors[slot].contents().assumingMemoryBound(to: UInt32.self)[1], EntityMotion.color(motion, at: 0, clip: .still))
        }
        XCTAssertGreaterThan(buffers.gpuBytes, without.gpuBytes)
    }

    func testModelAndIsolateColorsMatchNativeReferenceAndRemainStaticWithoutPlayback() async throws {
        let materials = try TestResources.java1211Materials()
        let saved = entity()
        let before = saved.data
        let mesh = try SurfaceMesh.build(entity: saved, materials: materials)
        let selection = try SelectionModel.build(mesh, materials: materials)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        let model = try await renderer.prepareModel(selection)
        let eye = selection.center + SIMD3<Float>(0, 0, -1)
        let time = 5.25 / 20
        func modelImage(_ model: RenderModel, at seconds: Double, enabled: Bool, textureTime: Double = 0) async -> [UInt8] {
            let frame = ModelFrame(
                texture: target, eye: eye, center: selection.center, aspect: 1, animatedTextures: false, animatedEntities: enabled,
                time: textureTime, entityTime: seconds, entityClip: .idle, entityClipTime: seconds)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }, completion: { done.resume() }) }
            }
            return pixels(target)
        }
        let still = await modelImage(model, at: 0, enabled: false)
        let moving = await modelImage(model, at: time, enabled: true)
        XCTAssertNotEqual(still, moving)
        let paused = await modelImage(model, at: time, enabled: true, textureTime: 400)
        let laterStill = await modelImage(model, at: 400, enabled: false)
        XCTAssertEqual(moving, paused)
        XCTAssertEqual(still, laterStill)
        let reference = try JSONSerialization.jsonObject(
            with: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeExperienceOrb.json")))
        let samples = try XCTUnwrap((reference as? [String: Any])?["samples"] as? [[String: Any]])
        let sample = try XCTUnwrap(samples.first { ($0["value"] as? Int) == 7 && ($0["ticks"] as? Int) == 5 && ($0["partial"] as? Double) == 0.25 })
        let vertex = try XCTUnwrap((sample["vertices"] as? [[String: Any]])?.first)
        let rgba = try XCTUnwrap(vertex["rgba"] as? [NSNumber]).map(\.floatValue)
        let color = SIMD4(rgba[0], rgba[1], rgba[2], rgba[3]) / 255
        func bake(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
            vertices.map { vertex in
                let reference = UInt32(vertex.texture.w)
                let index = Int(RenderPreviewMotion(reference))
                let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                let moved = index == 0 ? point : EntityMotion.sample(selection.motions[index - 1], at: time, forward: SIMD3(0, 0, 1)).point(point)
                return PreviewVertex(
                    position: SIMD4(moved, vertex.position.w),
                    texture: SIMD4(
                        vertex.texture.x, vertex.texture.y, vertex.texture.z,
                        Float(RenderPackPreviewReference(RenderPreviewMetadata(reference), 0, RenderPreviewLightSample(reference)))),
                    color: color, shade: vertex.shade, ambient: vertex.ambient)
            }
        }
        let baked = SelectionModel(
            opaque: bake(selection.opaque), translucent: bake(selection.translucent), center: selection.center, radius: selection.radius,
            faces: selection.faces, overlays: bake(selection.overlays))
        let expected = try await renderer.prepareModel(baked)
        let actualReference = await modelImage(expected, at: 0, enabled: false)
        XCTAssertLessThanOrEqual(zip(moving, actualReference).map { abs(Int($0) - Int($1)) }.max() ?? 0, 1)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
        let cached = try TerrainPacketCodec.decode(
            XCTUnwrap(TerrainPacketCodec.encode(packet)), address: column.address, layerCount: materials.textures.count,
            modelCount: materials.models?.quads.count ?? 0)
        XCTAssertEqual(cached.motions, packet.motions)
        let isolation = try await renderer.prepareIsolation([packet])
        let restored = try await renderer.prepareIsolation([cached])
        func scene(_ seconds: Double, enabled: Bool, terrain: IsolatedTerrain) async -> [UInt8] {
            let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
            var frame = DrawableFrame(texture: target, camera: camera, view: ViewOptions(animatedTextures: false))
            frame.isolation = BlockSelection(.init(x: -2, y: -2, z: -2), .init(x: 2, y: 2, z: 2))
            frame.isolatedTerrain = terrain
            frame.animatedEntities = enabled
            frame.entityTime = seconds
            frame.entityClipTime = seconds
            frame.entityClip = .idle
            frame.view.savedLighting = false
            frame.view.distanceFog = false
            frame.view.clouds = false
            frame.view.weather = false
            let submission = frame
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.draw(submission) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            return pixels(target)
        }
        let original = await scene(0, enabled: false, terrain: isolation)
        let animated = await scene(time, enabled: true, terrain: isolation)
        let later = await scene(500, enabled: false, terrain: isolation)
        let fromCache = await scene(time, enabled: true, terrain: restored)
        XCTAssertNotEqual(original, animated)
        XCTAssertEqual(original, later)
        XCTAssertEqual(animated, fromCache)
        XCTAssertEqual(saved.data, before)
        await renderer.finish()
    }

    private func entity() -> WorldEntity {
        WorldEntity(
            id: "minecraft:experience_orb", position: .zero, yaw: 0,
            data: .compound([
                "id": .string("minecraft:experience_orb"), "Value": .short(7), "Age": .short(200), "UUID": .ints([1, 2, 3, 4]), "Foreign": .long(42),
                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            ]))
    }
    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }
    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: 96 * 96 * 4)
        texture.getBytes(&result, bytesPerRow: 96 * 4, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0)
        return result
    }
}
