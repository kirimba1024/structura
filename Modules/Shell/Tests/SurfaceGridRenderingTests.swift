import Assets
import Meshing
import Metal
import RenderStyle
import Rendering
import WorldModel
import XCTest
import simd

final class SurfaceGridRenderingTests: XCTestCase {
    func testChunkGridKeepsWallInteriorsAndLinesAtEveryBoundary() async throws {
        let materials = MaterialLibrary(
            textures: [
                .init(name: "solid", rgba: Array(repeating: 255, count: 1024)),
                .init(name: "glass", rgba: Array(repeating: [255, 255, 255, 128] as [UInt8], count: 256).flatMap { $0 }),
            ], layers: ["solid": 0, "glass": 1])
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var revision: UInt64 = 0
        do {
            for blend in [false, true] {
                for face in [0, 4, 3] as [UInt32] {
                    var reference: [UInt8]?
                    for plane in face == 3 ? [0] : [-1, 0, 15, 16] {
                        revision += 1
                        let packet = packet(face: face, plane: plane, blend: blend)
                        _ = await renderer.retain([packet.address], revision: revision)
                        await renderer.invalidate([packet.address], documentRevision: revision)
                        _ = try await renderer.install([packet], documentRevision: revision)
                        let (focus, forward): (SIMD3<Float>, SIMD3<Float>) =
                            switch face {
                            case 0: (.init(Float(plane), 8, 8), .init(1, 0, 0))
                            case 4: (.init(8, 8, Float(plane)), .init(0, 0, 1))
                            default: (.init(8, 1, 8), simd_normalize(SIMD3<Float>(0, -1, -0.05)))
                            }
                        let camera = CameraSnapshot(
                            position: SIMD3<Double>(focus - forward * 4), forward: forward, aspect: 1, inputAt: nil, orthographicSpan: 16)
                        var frame = DrawableFrame(texture: texture, camera: camera)
                        frame.time = 0
                        frame.view.clouds = false
                        frame.view.weatherMode = .clear
                        frame.view.distanceFog = false
                        frame.view.savedLighting = false
                        frame.view.faceShading = false
                        frame.view.ambientOcclusion = false
                        frame.view.animatedTextures = false
                        let dry = try await pixels(renderer, frame)
                        frame.view.surfaceGrid = true
                        let grid = try await pixels(renderer, frame)
                        let center = (48 * 96 + 48) * 4
                        let edge = (48 * 96) * 4
                        XCTAssertGreaterThan(dry[center + 2], 150, "Missing test surface")
                        XCTAssertEqual(Array(grid[center..<center + 4]), Array(dry[center..<center + 4]), "Wall/floor tinted: \(face), \(plane), \(blend)")
                        XCTAssertLessThan(grid[edge + 2], dry[edge + 2], "Grid line disappeared: \(face), \(plane), \(blend)")
                        if let reference { XCTAssertEqual(grid, reference, "Grid changed with wall position: \(face), \(plane), \(blend)") }
                        reference = grid
                    }
                }
            }
        } catch {
            await renderer.finish()
            throw error
        }
        await renderer.finish()
    }

    private func packet(face: UInt32, plane: Int, blend: Bool) -> TerrainPacket {
        let address = ColumnAddress(x: face == 0 ? plane >> 4 : 0, z: face == 4 ? plane >> 4 : 0)
        let quads = (0..<16).flatMap { a in
            (0..<16).map { b in
                let position =
                    switch face {
                    case 0: RenderPackPosition(UInt32(plane & 15), Int32(a), UInt32(b))
                    case 4: RenderPackPosition(UInt32(b), Int32(a), UInt32(plane & 15))
                    default: RenderPackPosition(UInt32(a), 0, UInt32(b))
                    }
                return TerrainQuad(position: position, surface: UInt32(blend ? 1 : 0) | face << 16 | UInt32(blend ? 6 : 0) << 19, tint: 0xffff_ffff, shape: 0)
            }
        }
        let merged = QuadMerge.merge(quads)
        XCTAssertEqual(merged.count, 1)
        return TerrainPacket(
            address: address, opaque: blend ? [] : merged, translucent: blend ? merged : [], minimumY: 0, maximumY: 16, sourceFingerprint: 0,
            approximateStates: [])
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var bytes = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &bytes, bytesPerRow: frame.texture.width * 4, from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return bytes
    }
}
