import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import Synchronization
import WorldModel
import XCTest

final class MetalResourceRegressionTests: XCTestCase {
    func testSceneObjectsBehindWaterMatchColumnObjectsAndKeepThePreviewMask() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: [:])
        let objects = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "fixture", creatures: [:], models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "water_still", rgba: (0..<256).flatMap { _ in [UInt8(20), 80, 240, 180] })], layers: ["water_still": 0],
            objects: objects)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        let water = TerrainQuad(position: RenderPackPosition(0, 0, 1), surface: UInt32(4 << 16 | 2 << 19), tint: 0xffffff, shape: 0)
        let object = ObjectQuad(points: [SIMD3(0, 0, 3), SIMD3(1, 0, 3), SIMD3(1, 1, 3), SIMD3(0, 1, 3)], uv: [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        var packet = TerrainPacket(
            address: address, opaque: [], translucent: [water], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [], objects: [object])
        let target = try texture(device)
        let camera = CameraSnapshot(position: SIMD3(0.5, 0.5, -3), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        var frame = DrawableFrame(texture: target, camera: camera, view: ViewOptions(faceShading: false, ambientOcclusion: false, animatedTextures: false))
        func pixel() async throws -> [UInt8] {
            let submission = frame
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(submission) { _, error in done.resume(returning: error) } }
            }
            XCTAssertNil(error)
            return center(target)
        }
        _ = try await renderer.install([packet], documentRevision: 1)
        let expected = try await pixel()
        XCTAssertNotEqual(expected, [255, 255, 255, 255])
        packet.objects = []
        _ = try await renderer.install([packet], documentRevision: 2)
        try await renderer.setSceneObjects(SceneObjects(origin: .zero, quads: [object]))
        let actual = try await pixel()
        XCTAssertEqual(actual, expected)
        let waterPosition = BlockPosition(x: 0, y: 0, z: 1)
        frame.preview = try await renderer.preparePreview(
            PreviewGeometry(vertices: [], origin: waterPosition, changedCells: 1, replacedBlocks: [waterPosition]))
        let masked = try await pixel()
        XCTAssertEqual(masked, [255, 255, 255, 255])
        await renderer.finish()
    }

    func testTextureAnimationCanPauseAndResumeAcrossReusableModelSlots() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(
            textures: [tile("animated", [255, 0, 0, 255]), tile("frame", [0, 255, 0, 255]), tile("static", [0, 0, 255, 255])],
            layers: ["animated": 0, "static": 2], animations: [TextureAnimation(base: 0, frames: [0, 1], durations: [1, 1], interpolate: false)])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let points: [SIMD3<Float>] = [SIMD3(-1, -1, 0), SIMD3(-1, 1, 0), SIMD3(1, 1, 0), SIMD3(1, -1, 0)]
        func model(layer: Float) -> SelectionModel {
            SelectionModel(
                opaque: [0, 1, 2, 0, 2, 3].map {
                    PreviewVertex(position: SIMD4(points[$0], Float(RenderSurfaceTwoSided)), texture: SIMD4(0.5, 0.5, layer, 0), color: SIMD4(repeating: 1))
                }, translucent: [], center: .zero, radius: 1, faces: 1)
        }
        let target = try texture(device)
        let failure = Mutex<String?>(nil)
        let animated = try await renderer.prepareModel(model(layer: 0))
        for enabled in [true, false, true, false, true] {
            let frame = ModelFrame(texture: target, eye: SIMD3(0, 0, -3), center: .zero, aspect: 1, animatedTextures: enabled, time: 0.075)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.drawModel(frame, model: animated, onFailure: { message in failure.withLock { $0 = message } }, completion: { done.resume() })
                }
            }
            XCTAssertNil(failure.withLock { $0 })
            XCTAssertEqual(center(target), enabled ? [0, 255, 0, 255] : [0, 0, 255, 255])
        }
        let still = try await renderer.prepareModel(model(layer: 2))
        let frame = ModelFrame(texture: target, eye: SIMD3(0, 0, -3), center: .zero, aspect: 1, animatedTextures: true, time: 0.075)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: still, completion: { done.resume() }) }
        }
        XCTAssertEqual(center(target), [255, 0, 0, 255])
        await renderer.finish()
        let profiles = await renderer.liveMetrics()
        let profile = try XCTUnwrap(profiles.first)
        XCTAssertEqual(profile.context.scene, "Model")
        XCTAssertEqual(profile.samples, 6)
        XCTAssertEqual(profile.drawCalls, 2)
        XCTAssertEqual(profile.quads, 2)
        XCTAssertNil(profile.fps)
    }

    private func tile(_ name: String, _ rgba: [UInt8]) -> TexturePixels {
        TexturePixels(name: name, rgba: (0..<TexturePixels.pixelCount).flatMap { _ in rgba })
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func center(_ texture: any MTLTexture) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        texture.getBytes(&pixels, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
        let offset = (32 * 64 + 32) * 4
        return Array(pixels[offset..<offset + 4])
    }
}
