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
    func testModelAndIsolateKeepTheNativeStaticOrbAcrossFrameTimes() async throws {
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
        func modelImage(_ model: RenderModel, at time: Double) async -> [UInt8] {
            let frame = ModelFrame(
                texture: target, eye: eye, center: selection.center, aspect: 1, animatedTextures: false, time: time)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }, completion: { done.resume() }) }
            }
            return pixels(target)
        }
        let first = await modelImage(model, at: 0)
        let later = await modelImage(model, at: 400)
        XCTAssertEqual(first, later)
        let reference = try JSONSerialization.jsonObject(
            with: Data(contentsOf: TestResources.repositoryURL("Modules/Engine/Meshing/Tests/Fixtures/NativeExperienceOrb.json")))
        let samples = try XCTUnwrap((reference as? [String: Any])?["samples"] as? [[String: Any]])
        let sample = try XCTUnwrap(samples.first { ($0["value"] as? Int) == 7 })
        let vertex = try XCTUnwrap((sample["vertices"] as? [[String: Any]])?.first)
        let rgba = try XCTUnwrap(vertex["rgba"] as? [NSNumber]).map(\.floatValue)
        let color = SIMD4(rgba[0], rgba[1], rgba[2], rgba[3]) / 255
        func bake(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
            vertices.map { vertex in
                let reference = UInt32(vertex.texture.w)
                let index = Int(RenderPreviewBillboard(reference))
                let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                let moved = index == 0 ? point : selection.billboards[index - 1].transform(toward: SIMD3(0, 0, 1)).point(point)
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
        let actualReference = await modelImage(expected, at: 0)
        XCTAssertLessThanOrEqual(zip(first, actualReference).map { abs(Int($0) - Int($1)) }.max() ?? 0, 1)
        let column = ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [saved])
        let empty = TerrainPacket(address: column.address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let packet = try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: empty, column: column)
        let cached = try TerrainPacketCodec.decode(
            XCTUnwrap(TerrainPacketCodec.encode(packet)), address: column.address, layerCount: materials.textures.count,
            modelCount: materials.models?.quads.count ?? 0)
        XCTAssertEqual(cached.billboards, packet.billboards)
        let isolation = try await renderer.prepareIsolation([packet])
        let restored = try await renderer.prepareIsolation([cached])
        func scene(_ time: Double, terrain: IsolatedTerrain) async -> [UInt8] {
            let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
            var frame = DrawableFrame(texture: target, camera: camera, view: ViewOptions(animatedTextures: false))
            frame.isolation = BlockSelection(.init(x: -2, y: -2, z: -2), .init(x: 2, y: 2, z: 2))
            frame.isolatedTerrain = terrain
            frame.time = time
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
        let original = await scene(0, terrain: isolation)
        let laterScene = await scene(500, terrain: isolation)
        let fromCache = await scene(0, terrain: restored)
        XCTAssertEqual(original, laterScene)
        XCTAssertEqual(original, fromCache)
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
