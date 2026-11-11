import Assets
import Meshing
import Metal
import QuartzCore
import Voxel
import WorldModel
import XCTest

@testable import Rendering

final class RenderMaterialReuseTests: XCTestCase {
    func testConcurrentPreparationSharesOnlyTheSameLibraryAndDoesNotRetainReleasedResources() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let store = RenderMaterialStore()
        let materials = library()
        let copy = materials
        var resources = try await withThrowingTaskGroup(of: RenderMaterials.self) { group in
            for _ in 0..<8 { group.addTask { try store.resources(device: device, materials: copy) } }
            var values: [RenderMaterials] = []
            for try await value in group { values.append(value) }
            return values
        }
        let identity = ObjectIdentifier(try XCTUnwrap(resources.first))
        XCTAssertTrue(resources.allSatisfy { ObjectIdentifier($0) == identity })
        let independent = try store.resources(device: device, materials: library())
        XCTAssertNotEqual(ObjectIdentifier(independent), identity)
        weak let released = resources.first
        resources.removeAll()
        XCTAssertNil(released)
        let rebuilt = try store.resources(device: device, materials: materials)
        XCTAssertFalse(rebuilt === independent)
    }

    func testSharedTexturesPreserveIndependentAnimationAndSurviveAnotherRendererFinishing() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let store = RenderMaterialStore()
        let materials = library()
        let opened = CACurrentMediaTime() - 75_000
        let first = try MetalRenderer(device: device, materials: materials, openedAt: opened, materialStore: store)
        let second = try MetalRenderer(device: device, materials: materials, openedAt: opened, materialStore: store)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: opened)
        XCTAssertTrue(first.materialResources === second.materialResources)
        XCTAssertTrue(first.materialResources.texture === second.materialResources.texture)
        XCTAssertTrue(first.materialResources.objectTexture === second.materialResources.objectTexture)
        XCTAssertTrue(first.materialResources.models === second.materialResources.models)
        XCTAssertFalse(first.materialResources === reference.materialResources)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let columns = try ClipboardColumns.build(value)
        let packets = columns.values.map { TerrainMesher.build($0, neighbors: columns, materials: materials) }
        for renderer in [first, second, reference] {
            _ = await renderer.retain(Set(columns.keys), revision: 1)
            _ = try await renderer.install(packets, documentRevision: 0)
        }
        let red = try await Self.image(reference, animated: false)
        let blue = try await Self.image(reference, animated: true)
        XCTAssertNotEqual(red, blue)
        for _ in 0..<6 {
            async let stationary = Self.image(first, animated: false)
            async let animated = Self.image(second, animated: true)
            let pixels = try await (stationary, animated)
            XCTAssertEqual(pixels.0, red)
            XCTAssertEqual(pixels.1, blue)
        }
        await first.finish()
        let surviving = try await Self.image(second, animated: true)
        XCTAssertEqual(surviving, blue)
        await second.finish()
        await reference.finish()
    }

    private func library() -> MaterialLibrary {
        let red = (0..<256).flatMap { _ -> [UInt8] in [230, 40, 20, 255] }
        let blue = (0..<256).flatMap { _ -> [UInt8] in [20, 40, 230, 255] }
        return MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: red), TexturePixels(name: "stone@1", rgba: blue)], layers: ["stone": 0],
            animations: [TextureAnimation(base: 0, frames: [0, 1], durations: [1_000_000, 1_000_000], interpolate: false)])
    }

    private static func image(_ renderer: MetalRenderer, animated: Bool) async throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        var frame = DrawableFrame(texture: texture, camera: CameraSnapshot(position: SIMD3(0.5, 0.5, -3), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
        frame.view.animatedTextures = animated
        let error = await withCheckedContinuation { done in
            Task { [frame] in await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        texture.getBytes(&bytes, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0)
        return bytes
    }
}
