import Assets
import Diagnostics
import Meshing
import Metal
import RenderStyle
import WorldModel
import XCTest
import simd

@testable import Rendering

@MainActor final class TransparentOrderContinuityTests: XCTestCase {
    func testFilteredDrawCannotOverwriteAReusableOrderInAnySlot() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for filteredSlot in [0, 1] {
            let words: [UInt32] = [11, 22]
            let geometry = try XCTUnwrap(words.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
            let order = try XCTUnwrap(
                BlendOrder.prepare(
                    centers: [SIMD4(0, 0, 2, 0), SIMD4(0, 0, 0, 0)], sources: [0, 1], geometry: geometry, stride: 4, slots: 3, device: device))
            let camera = CameraFrame(
                right: .init(1, 0, 0, 0), up: .init(0, 1, 0, 0), forward: .init(0, 0, 1, 0), projection: .init(1, 1, 0.05, 0))
            let origin = SIMD3<Float>(0, 0, 2)
            let initial = try indices(order.ordered(slot: 0, origin: origin, camera: camera, reuse: .terrain))
            if filteredSlot == 1 {
                XCTAssertEqual(try indices(order.ordered(slot: 1, origin: origin, camera: camera, reuse: .terrain)), initial)
            }
            let filtered = try indices(order.ordered(slot: filteredSlot, origin: origin, camera: camera, visible: { $0 == 1 }, reuse: .terrain))
            let restored = try indices(order.ordered(slot: filteredSlot, origin: origin, camera: camera, reuse: .terrain))
            let other = try indices(order.ordered(slot: 2, origin: origin, camera: camera, reuse: .terrain))
            let reference = try indices(order.ordered(slot: 2, origin: origin, camera: camera))
            XCTAssertEqual(initial, [0, 1])
            XCTAssertEqual(filtered, [1])
            XCTAssertEqual(reference, initial)
            XCTAssertEqual(restored, initial)
            XCTAssertEqual(other, initial)
        }
    }

    func testCancellingAMaskedPreviewRestoresTheOriginalTransparentWorld() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let colors: [(String, [UInt8])] = [("red", [255, 0, 0, 128]), ("blue", [0, 0, 255, 128])]
        let materials = MaterialLibrary(
            textures: colors.map { TexturePixels(name: $0.0, rgba: Array(repeating: $0.1, count: 256).flatMap { $0 }) }, layers: [:])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160, height: 120, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        func quad(texture: UInt32, z: UInt32) -> TerrainQuad {
            TerrainQuad(
                position: RenderPackPosition(0, 0, z),
                surface: texture | 4 << RenderTerrainFaceShift | BlockSurface.translucent.rawValue << RenderTerrainKindShift,
                tint: 0xffff_ffff, shape: 0)
        }
        let packet = TerrainPacket(
            address: .init(x: 0, z: 0), opaque: [], translucent: [quad(texture: 0, z: 2), quad(texture: 1, z: 0)],
            minimumY: 0, maximumY: 3, sourceFingerprint: 0, approximateStates: [])
        _ = await renderer.retain([packet.address], revision: 1)
        let eye = SIMD3<Double>(0.5, 0.5, -2)
        let camera = CameraSnapshot(position: eye, forward: .init(0, 0, 1), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.faceShading = false
        frame.view.ambientOcclusion = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        frame.view.animatedTextures = false
        frame.time = 0
        let far = BlockPosition(x: 0, y: 0, z: 2)
        let near = BlockPosition.zero
        for (index, points) in [[far], [near], [far, near]].enumerated() {
            _ = try await renderer.install([packet], documentRevision: UInt64(index * 2 + 1))
            let before = await pixels(renderer, frame)
            frame.preview = try await renderer.preparePreview(
                PreviewGeometry(vertices: [], origin: .zero, changedCells: points.count, replacedBlocks: points))
            XCTAssertNotNil(frame.preview)
            let masked = await pixels(renderer, frame)
            frame.preview = nil
            let cancelled = await pixels(renderer, frame)
            let repeated = await pixels(renderer, frame)
            var moved = DrawableFrame(
                texture: texture, camera: CameraSnapshot(position: eye + SIMD3(0, 0, -4), forward: .init(0, 0, 1), aspect: 4 / 3, inputAt: nil),
                view: frame.view)
            moved.time = 0
            _ = await pixels(renderer, moved)
            let recovered = await pixels(renderer, frame)
            _ = try await renderer.install([packet], documentRevision: UInt64(index * 2 + 2))
            let fresh = await pixels(renderer, frame)
            XCTAssertGreaterThan(differences(before, masked), 20)
            XCTAssertEqual(differences(before, recovered), 0)
            XCTAssertEqual(differences(before, fresh), 0)
            XCTAssertEqual(differences(before, cancelled), 0)
            XCTAssertEqual(differences(before, repeated), 0)
        }
        await renderer.finish()
    }

    private func indices(_ draw: BlendDraw?) throws -> [UInt32] {
        let draw = try XCTUnwrap(draw)
        return Array(UnsafeBufferPointer(start: draw.buffer.contents().assumingMemoryBound(to: UInt32.self), count: draw.count))
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var result = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &result, bytesPerRow: frame.texture.width * 4, from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return result
    }

    private func differences(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).filter { i in (0..<3).contains { abs(Int(a[i + $0]) - Int(b[i + $0])) > 8 } }.count
    }
}
