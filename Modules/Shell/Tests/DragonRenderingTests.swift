import Analysis
import Assets
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@MainActor final class DragonRenderingTests: XCTestCase {
    func testCompleteDragonHasReadableFrontSideAndBackViews() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let data: NBT = .compound([
            "id": .string("minecraft:ender_dragon"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "DragonPhase": .int(0),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let model = try SelectionModel.build(SurfaceMesh.build(entity: entity, materials: materials), materials: materials)
        let shape = try XCTUnwrap(EntityShape.build(entity, materials: materials))
        XCTAssertNotNil(shape.labelAnchor)
        XCTAssertLessThan(shape.labelPosition().z, entity.position.z - 3)
        XCTAssertEqual(model.faces, 390)
        let width = 384
        let height = 288
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let ready = try await renderer.prepareModel(model)
        for (name, direction) in [("front", SIMD3<Float>(0.7, 0.4, -1)), ("side", SIMD3<Float>(1, 0.2, 0.1)), ("back", SIMD3<Float>(-0.7, 0.5, 1))] {
            let eye = model.center + simd_normalize(direction) * model.radius * 2.8
            let frame = ModelFrame(texture: texture, eye: eye, center: model.center, aspect: Float(width) / Float(height), animatedTextures: false, time: 0)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            let background = Array(pixels[0..<4])
            let visible = stride(from: 0, to: pixels.count, by: 4).filter { Array(pixels[$0..<$0 + 4]) != background }
            XCTAssertGreaterThan(visible.count, 1000, name)
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for offset in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(offset, offset + 2) }
                try ExportImages.png(pixels, width: width, height: height).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("dragon-assembled-" + name + ".png"))
            }
        }
        await renderer.finish()
    }
}
