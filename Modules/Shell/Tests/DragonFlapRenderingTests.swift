import Analysis
import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import Streaming
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class DragonFlapRenderingTests: XCTestCase {
    func testDragonPlaybackMovesInModelAndIsolateAndRespectsPauseAndStill() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 160, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for phase in [0, 5] {
            let data: NBT = .compound([
                "id": .string("minecraft:ender_dragon"), "DragonPhase": .int(Int32(phase)),
                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Foreign": .long(42),
            ])
            let entity = WorldEntity(id: "minecraft:ender_dragon", position: .zero, yaw: 0, data: data)
            XCTAssertEqual(ModelPlayback.clips(entity: entity, animationReady: true, reduceMotion: false, models: materials.objects), [.still, .idle])
            XCTAssertEqual(ModelPlayback.clips(entity: entity, animationReady: true, reduceMotion: true, models: materials.objects), [.still])
            let playback = ModelPlayback()
            let duration = EntityAnimationClips.duration(.idle, entity: entity, models: materials.objects)
            playback.select(.idle, duration: duration, at: 0)
            playback.seek(duration / 4, at: 0)
            let selectedTime = playback.time(at: 0)
            XCTAssertEqual(playback.time(at: 100), selectedTime)
            let selection = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
            XCTAssertTrue(selection.hasIdleAnimation)
            let model = try await renderer.prepareModel(selection)
            let eye = ModelOrbit(azimuth: 35).eye(
                center: selection.center, radius: selection.radius * 1.5, aspect: 1, projectionTangent: CameraSnapshot.tangent)
            func image(_ time: Double, animated: Bool, model: RenderModel, clock: Double = 0) async -> [UInt8] {
                let frame = ModelFrame(
                    texture: target, eye: eye, center: selection.center, aspect: 1, animatedTextures: false, animatedEntities: animated,
                    time: clock, entityTime: time, entityClip: .idle, entityClipTime: time)
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }, completion: { done.resume() }) }
                }
                return pixels(target)
            }
            let still = await image(0, animated: false, model: model)
            let moving = await image(selectedTime, animated: true, model: model)
            let paused = await image(selectedTime, animated: true, model: model, clock: 100)
            let later = await image(100, animated: false, model: model)
            XCTAssertNotEqual(still, moving)
            XCTAssertEqual(moving, paused)
            XCTAssertEqual(still, later)
            func bake(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
                vertices.map { vertex in
                    let reference = UInt32(vertex.texture.w)
                    let index = Int(RenderPreviewMotion(reference))
                    let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                    let moved = index == 0 ? point : EntityMotion.sample(selection.motions[index - 1], at: selectedTime).point(point)
                    return PreviewVertex(
                        position: SIMD4(moved, vertex.position.w),
                        texture: SIMD4(
                            vertex.texture.x, vertex.texture.y, vertex.texture.z,
                            Float(RenderPackPreviewReference(RenderPreviewMetadata(reference), 0, RenderPreviewLightSample(reference)))),
                        color: vertex.color, shade: vertex.shade, ambient: vertex.ambient)
                }
            }
            let expected = SelectionModel(
                opaque: bake(selection.opaque), translucent: bake(selection.translucent), center: selection.center, radius: selection.radius,
                faces: selection.faces, overlays: bake(selection.overlays))
            let reference = try await renderer.prepareModel(expected)
            let cpu = await image(0, animated: false, model: reference)
            XCTAssertLessThan(zip(cpu, moving).filter { abs(Int($0.0) - Int($0.1)) > 2 }.count, 200)
            let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [entity])
            let empty = TerrainPacket(
                address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
            let staticPacket = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
            let cached = try TerrainPacketCodec.decode(
                XCTUnwrap(TerrainPacketCodec.encode(staticPacket)), address: column.address, layerCount: materials.textures.count,
                modelCount: materials.models?.quads.count ?? 0)
            XCTAssertTrue(cached.motions.isEmpty)
            XCTAssertEqual(cached.objects.count, staticPacket.objects.count)
            for (actual, expected) in zip(cached.objects, staticPacket.objects) {
                XCTAssertEqual(actual.points, expected.points)
                XCTAssertEqual(actual.material, expected.material)
                XCTAssertEqual(
                    [actual.geometry.uv0, actual.geometry.uv1, actual.geometry.uv2, actual.geometry.uv3],
                    [expected.geometry.uv0, expected.geometry.uv1, expected.geometry.uv2, expected.geometry.uv3])
            }
            let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column, animate: true)
            XCTAssertNil(try TerrainPacketCodec.encode(packet))
            let terrain = try await renderer.prepareIsolation([packet])
            func scene(_ time: Double, animated: Bool) async -> [UInt8] {
                let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: simd_normalize(selection.center - eye), aspect: 1, inputAt: nil)
                var frame = DrawableFrame(texture: target, camera: camera)
                frame.isolation = BlockSelection(.init(x: -16, y: -16, z: -16), .init(x: 16, y: 24, z: 16))
                frame.isolatedTerrain = terrain
                frame.view.animatedTextures = false
                frame.view.savedLighting = false
                frame.view.distanceFog = false
                frame.view.clouds = false
                frame.view.weather = false
                frame.animatedEntities = animated
                frame.entityTime = time
                frame.entityClipTime = time
                frame.entityClip = .idle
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
            let sceneStill = await scene(0, animated: false)
            let sceneMoving = await scene(selectedTime, animated: true)
            let scenePaused = await scene(selectedTime, animated: true)
            let sceneLater = await scene(100, animated: false)
            XCTAssertNotEqual(sceneStill, sceneMoving)
            XCTAssertEqual(sceneMoving, scenePaused)
            XCTAssertEqual(sceneStill, sceneLater)
            XCTAssertEqual(entity.data, data)
        }
        await renderer.finish()
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        result.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return result
    }
}
