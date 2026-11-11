import Analysis
import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

final class DisplayRenderingTests: XCTestCase {
    func testBillboardAndOpacityMatchBakedGeometryWithAnimationDisabled() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let data: NBT = .compound([
            "id": .string("minecraft:text_display"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "billboard": .string("center"), "text": .string("\"WWW\""), "background": .int(0), "text_opacity": .byte(96),
        ])
        let entity = WorldEntity(id: "minecraft:text_display", position: .zero, yaw: 0, data: data)
        let selection = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
        let model = try await renderer.prepareModel(selection)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        for eye in [SIMD3<Float>(0, 0.1, -2), SIMD3(2, 0.1, 0)] {
            func image(_ model: RenderModel) async -> [UInt8] {
                let frame = ModelFrame(texture: target, eye: eye, center: SIMD3(0, 0.1, 0), aspect: 1, animatedTextures: false, animatedEntities: false)
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }, completion: { done.resume() }) }
                }
                var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
                target.getBytes(&bytes, bytesPerRow: 96 * 4, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0)
                return bytes
            }
            func bake(_ vertices: [PreviewVertex]) -> [PreviewVertex] {
                vertices.map { vertex in
                    let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                    let facing = eye.x == 0 ? SIMD3(-point.x, point.y, -point.z) : SIMD3(point.z, point.y, -point.x)
                    let reference = UInt32(vertex.texture.w)
                    return PreviewVertex(
                        position: SIMD4(facing, vertex.position.w),
                        texture: SIMD4(
                            vertex.texture.x, vertex.texture.y, vertex.texture.z,
                            Float(RenderPackPreviewReference(RenderPreviewMetadata(reference), 0, RenderPreviewLightSample(reference)))), color: vertex.color)
                }
            }
            let baked = SelectionModel(
                opaque: bake(selection.opaque), translucent: bake(selection.translucent), center: selection.center, radius: selection.radius,
                faces: selection.faces, overlays: bake(selection.overlays))
            let reference = try await renderer.prepareModel(baked)
            let actual = await image(model)
            let expected = await image(reference)
            XCTAssertLessThan(zip(actual, expected).filter { abs(Int($0.0) - Int($0.1)) > 2 }.count, 50)
        }
        await renderer.finish()
    }

    func testTrackpadRotationKeepsCenteredBillboardsFacingTheCamera() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let data: NBT = .compound([
            "id": .string("minecraft:text_display"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "billboard": .string("center"), "text": .string("\"WWW\""), "background": .int(0),
        ])
        let entity = WorldEntity(id: "minecraft:text_display", position: .zero, yaw: 0, data: data)
        let geometry = try EntityPreview.build(before: entity, after: entity, materials: materials).geometry
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func image(_ frame: DrawableFrame) async throws -> [UInt8] {
            let failure = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
            }
            if let failure { throw WorldError.invalid(failure) }
            var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
            texture.getBytes(&bytes, bytesPerRow: 96 * 4, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0)
            return bytes
        }
        let camera = CameraSnapshot(position: SIMD3(0, 0.1, -2), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.clouds = false
        frame.view.dayTime = nil
        frame.view.effectPreviews = false
        let empty = try await image(frame)
        frame.preview = try await renderer.preparePreview(geometry)
        let fixed = try await image(frame)
        XCTAssertGreaterThan(zip(empty, fixed).filter { abs(Int($0.0) - Int($0.1)) > 2 }.count, 50)
        frame.previewRotation = PreviewRotation(center: .zero, radians: .pi / 3)
        let rotated = try await image(frame)
        XCTAssertLessThan(zip(fixed, rotated).filter { abs(Int($0.0) - Int($0.1)) > 2 }.count, 32)
        XCTAssertEqual(entity.data, data)
        await renderer.finish()
    }
}
