import Assets
import Meshing
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

final class WaterloggedDepthRenderingTests: XCTestCase {
    func testWetSlabsKeepTheirSolidColorAndOpenWaterAcrossEverySideInMetal() async throws {
        let materials = try WaterloggedDepthFixture.materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let point = WaterloggedDepthFixture.point
        let focus = point.vector + SIMD3(0.5, 0.5, 0.5)
        let sides: [SIMD3<Float>] = [.init(1, 0, 0), .init(-1, 0, 0), .init(0, 0, 1), .init(0, 0, -1)]
        do {
            _ = await renderer.retain([point.column], revision: 1)
            for type in ["bottom", "top"] {
                for side in sides {
                    let camera = CameraSnapshot(position: focus + SIMD3<Double>(side) * 4, forward: -side, aspect: 1, inputAt: nil, orthographicSpan: 1.2)
                    var frame = DrawableFrame(texture: texture, camera: camera)
                    frame.time = 0
                    frame.view.animatedTextures = false
                    frame.view.clouds = false
                    frame.view.weatherMode = .clear
                    frame.view.distanceFog = false
                    frame.view.savedLighting = false
                    var images: [[UInt8]] = []
                    for wet in [false, true] {
                        let column = try WaterloggedDepthFixture.column(type: type, wet: wet)
                        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials, merge: false)
                        _ = try await renderer.install(packet)
                        images.append(try await pixels(renderer, frame))
                    }
                    let dry = images[0]
                    let wet = images[1]
                    let stone = stride(from: 0, to: dry.count, by: 4).filter { dry[$0 + 2] > 100 && dry[$0] < 5 && dry[$0 + 1] < 5 }
                    XCTAssertGreaterThan(stone.count, 100, "No visible stone in \(type), \(side)")
                    for offset in stone {
                        XCTAssertEqual(Array(dry[offset..<offset + 4]), Array(wet[offset..<offset + 4]), "Water repainted stone in \(type), \(side)")
                    }
                    XCTAssertNotEqual(dry, wet, "Open water disappeared in \(type), \(side)")
                }
            }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var pixels = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &pixels, bytesPerRow: frame.texture.width * 4,
            from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return pixels
    }
}
