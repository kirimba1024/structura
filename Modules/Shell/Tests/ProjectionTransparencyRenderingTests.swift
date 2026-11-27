import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import WorldModel
import XCTest

final class ProjectionTransparencyRenderingTests: XCTestCase {
    func testCPUTransparencyAndTintMatchTheSceneSRGBTarget() async throws {
        let colors: [[UInt8]] = [[0, 0, 0, 255], [255, 255, 255, 128], [255, 0, 0, 128], [0, 0, 255, 128], [128, 128, 128, 255]]
        let materials = MaterialLibrary(
            textures: colors.enumerated().map { .init(name: "color-\($0.offset)", rgba: Array(repeating: $0.element, count: 256).flatMap { $0 }) }, layers: [:])
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        let black = face(0, depth: 3, opaque: true)
        let scenes = [
            [black, face(1, depth: 2)],
            [black, face(2, depth: 2), face(3, depth: 1)],
            [face(4, depth: 1, opaque: true, tint: .init(64 / 255, 128 / 255, 1, 1))],
        ]
        do {
            for (index, faces) in scenes.enumerated() {
                let revision = UInt64(index + 2)
                await renderer.invalidate([address], documentRevision: revision)
                var packet = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
                packet.objects = faces.map { face in
                    let tint =
                        UInt32((face.color.x * 255).rounded()) | UInt32((face.color.y * 255).rounded()) << 8 | UInt32((face.color.z * 255).rounded()) << 16
                        | 0xff00_0000
                    return ObjectQuad(points: Array(face.points), uv: Array(face.uv), tint: tint, surface: face.material).textured(UInt16(face.texture))
                }
                _ = try await renderer.install([packet], documentRevision: revision)
                let camera = CameraSnapshot(position: .init(0.5, 0.5, -4), forward: .init(0, 0, 1), aspect: 1, inputAt: nil, orthographicSpan: 1)
                var frame = DrawableFrame(texture: texture, camera: camera)
                frame.time = 0
                frame.view.clouds = false
                frame.view.weatherMode = .clear
                frame.view.distanceFog = false
                frame.view.savedLighting = false
                frame.view.faceShading = false
                frame.view.ambientOcclusion = false
                frame.view.animatedTextures = false
                let actual = try await pixels(renderer, frame)
                let cpu = try OrthographicRaster.raster(.init(faces: faces, limitations: []), materials: materials, width: 16, height: 16) {
                    .init($0.x * 16, (1 - $0.y) * 16, $0.z)
                }
                let expected = Array(cpu.pixels[(8 * 16 + 8) * 4..<(8 * 16 + 8) * 4 + 4])
                for channel in 0..<3 {
                    XCTAssertLessThanOrEqual(
                        abs(Int(actual[(48 * 96 + 48) * 4 + 2 - channel]) - Int(expected[channel])), 1, "Scene \(index), channel \(channel)")
                }
                XCTAssertEqual(actual[(48 * 96 + 48) * 4 + 3], 255)
            }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func face(_ texture: Int, depth: Float, opaque: Bool = false, tint: SIMD4<Float> = .init(repeating: 1)) -> SurfaceFace {
        var material = SurfaceMaterial(alpha: opaque ? .opaque : .blend)
        material.flags |= RenderSurfaceEmissive
        return SurfaceFace(
            points: [.init(0, 0, depth), .init(1, 0, depth), .init(1, 1, depth), .init(0, 1, depth)],
            uv: Array(repeating: .zero, count: 4), texture: texture, color: tint, material: material)
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var pixels = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &pixels, bytesPerRow: frame.texture.width * 4, from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return pixels
    }
}
