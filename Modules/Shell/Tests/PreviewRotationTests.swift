import Assets
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

final class PreviewRotationTests: XCTestCase {
    func testDestinationMaterialKeepsItsColorsWhenThePreviewBecomesCommitted() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pixel: [UInt8] = [160, 70, 25, 255]
        let rgba = Array(repeating: pixel, count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: rgba)], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 120, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(0, 1, 6), forward: SIMD3(0, 0, -1), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.clouds = false
        frame.view.dayTime = nil
        frame.view.effectPreviews = false
        try await draw(frame, using: renderer)
        let empty = pixels(texture)
        var images: [[UInt8]] = []
        for mode: Float in [0, 2, 1] {
            let vertices = [
                SIMD4<Float>(-1, 0, 0, 1), SIMD4<Float>(1, 0, 0, 1), SIMD4<Float>(1, 2, 0, 1),
                SIMD4<Float>(-1, 0, 0, 1), SIMD4<Float>(1, 2, 0, 1), SIMD4<Float>(-1, 2, 0, 1),
            ].map {
                PreviewVertex(position: $0, texture: SIMD4(0.5, 0.5, 0, mode), color: SIMD4(repeating: 1))
            }
            frame.preview = try await renderer.preparePreview(PreviewGeometry(vertices: vertices, origin: .zero, changedCells: 1))
            try await draw(frame, using: renderer)
            images.append(pixels(texture))
        }
        XCTAssertNotEqual(images[0], empty)
        XCTAssertEqual(images[0], images[1])
        XCTAssertNotEqual(images[0], images[2])
        await renderer.finish()
    }

    func testEffectAndGeometryPositionsUseTheSameRotationAsBlocks() {
        let center = SIMD3<Double>(12, 7, -3)
        let point = SIMD3<Int>(2, -3, 5)
        let rotation = PreviewRotation(center: center, radians: RotationSense.radians(90, around: .y))
        let expected = center + SIMD3<Double>(BlockTransform(axis: .y, mirror: false).vector(point))
        XCTAssertLessThan(simd_length(rotation.point(center + SIMD3<Double>(point)) - expected), 1e-10)
    }
    func testGPUPreviewRotationMatchesRotatedVerticesAndLeavesTheOriginalBufferUsable() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 120, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let vertices = [
            SIMD4<Float>(-1, 0, 0, 1), SIMD4<Float>(2, 0, 0, 1), SIMD4<Float>(2, 2, 1, 1),
            SIMD4<Float>(-1, 0, 0, 1), SIMD4<Float>(2, 2, 1, 1), SIMD4<Float>(-1, 2, 1, 1),
        ].map {
            PreviewVertex(position: $0, texture: SIMD4(0.5, 0.5, 0, 0), color: SIMD4(0.9, 0.2, 0.3, 0.7))
        }
        let prepared = try await renderer.preparePreview(PreviewGeometry(vertices: vertices, origin: .zero, changedCells: 1))
        let original = try XCTUnwrap(prepared)
        let camera = CameraSnapshot(position: SIMD3(0, 3, 8), forward: simd_normalize(SIMD3<Float>(0, -0.25, -1)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera, preview: original)
        frame.time = 0
        frame.view.clouds = false
        frame.view.dayTime = nil
        frame.view.effectPreviews = false
        try await draw(frame, using: renderer)
        let unturned = pixels(texture)
        let angle = Double.pi / 3
        let center = SIMD3<Double>(0.5, 0, 0.5)
        frame.previewRotation = PreviewRotation(center: center, radians: angle)
        try await draw(frame, using: renderer)
        let rotated = pixels(texture)
        XCTAssertNotEqual(rotated, unturned)
        let c = Float(cos(angle))
        let s = Float(sin(angle))
        let transformed = vertices.map { vertex in
            let p = vertex.position
            let d = SIMD2(p.x - Float(center.x), p.z - Float(center.z))
            return PreviewVertex(
                position: SIMD4(Float(center.x) + d.x * c + d.y * s, p.y, Float(center.z) - d.x * s + d.y * c, p.w), texture: vertex.texture,
                color: vertex.color)
        }
        frame.preview = try await renderer.preparePreview(PreviewGeometry(vertices: transformed, origin: .zero, changedCells: 1))
        frame.previewRotation = nil
        try await draw(frame, using: renderer)
        XCTAssertLessThanOrEqual(zip(rotated, pixels(texture)).filter { $0 != $1 }.count, 16)
        frame.preview = original
        try await draw(frame, using: renderer)
        XCTAssertEqual(pixels(texture), unturned)
        await renderer.finish()
    }

    private func draw(_ frame: DrawableFrame, using renderer: MetalRenderer) async throws {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&values, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return values
    }
}
