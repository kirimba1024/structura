import Assets
import Meshing
import Metal
import RenderStyle
import WorldModel
import XCTest
import simd

@testable import Rendering

@MainActor final class BlendMipmapRenderingTests: XCTestCase {
    private let uv: [SIMD2<Float>] = [.init(0, 1), .init(1, 1), .init(1, 0), .init(0, 0)]

    func testSeparateChainsKeepTheirAlphaAndOpaqueResourcesReuseTheOriginalAllocation() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let resources = try RenderMaterials(device: device, materials: library())
        XCTAssertEqual(resources.blendMipmapLayers, [1, 0, 0])
        XCTAssertEqual(resources.texture.arrayLength, 3)
        XCTAssertEqual(resources.blendMipTexture.arrayLength, 1)
        XCTAssertEqual(sample(resources.texture, layer: 0), [0, 255, 0, 128])
        XCTAssertEqual(sample(resources.blendMipTexture, layer: 0), [0, 255, 0, 64])
        let opaque = MaterialLibrary(textures: [.init(name: "opaque", rgba: Array(repeating: 255, count: 1024))], layers: [:])
        let single = try RenderMaterials(device: device, materials: opaque)
        XCTAssertTrue(single.texture === single.blendMipTexture)
        XCTAssertEqual(single.blendMipmapLayers, [0])
    }

    func testSharedTextureUsesBlendOrCutoutMipmapsAcrossEverySceneAndModelPath() async throws {
        let materials = library()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let texture = try target(device)
        var revision: UInt64 = 2
        var blended: [String: [UInt8]] = [:]
        do {
            for cutout in [false, true] {
                for path in ["terrain", "object", "preview", "accepted", "model"] {
                    let actual = try await image(renderer, texture, materials: materials, path: path, layer: 0, cutout: cutout, revision: revision)
                    let expected = try await image(
                        reference, texture, materials: materials, path: path, layer: cutout ? 2 : 1, cutout: cutout, revision: revision)
                    XCTAssertEqual(actual, expected, "Wrong mipmap alpha in \(path), cutout=\(cutout)")
                    if cutout { XCTAssertNotEqual(actual, blended[path], "The opacity control is not visible in \(path)") } else { blended[path] = actual }
                    revision += 2
                }
            }
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await renderer.finish()
        await reference.finish()
    }

    func testAnimationUsesTheSampledFramesBlendChain() async throws {
        let frames = [binary(quarter: true), binary(quarter: false), uniform(alpha: 191)]
        let materials = MaterialLibrary(
            textures: frames.enumerated().map { .init(name: "frame-\($0.offset)", rgba: $0.element) }, layers: [:],
            animations: [.init(base: 0, frames: [1], durations: [1], interpolate: false)])
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let texture = try target(device)
        var revision: UInt64 = 2
        do {
            for path in ["terrain", "object", "preview", "accepted", "model"] {
                let actual = try await image(renderer, texture, materials: materials, path: path, layer: 0, cutout: false, revision: revision, animated: true)
                let expected = try await image(
                    reference, texture, materials: materials, path: path, layer: 2, cutout: false, revision: revision, animated: true)
                XCTAssertEqual(actual, expected, "Animation selected the base texture's chain in \(path)")
                revision += 2
            }
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await renderer.finish()
        await reference.finish()
    }

    private func library() -> MaterialLibrary {
        MaterialLibrary(
            textures: [
                .init(name: "shared", rgba: binary(quarter: true)),
                .init(name: "blend-control", rgba: uniform(alpha: 64)),
                .init(name: "cutout-control", rgba: uniform(alpha: 128)),
            ], layers: [:])
    }

    private func binary(quarter: Bool) -> [UInt8] {
        (0..<256).flatMap { i -> [UInt8] in
            let selected = i % 16 % 2 == 0 && i / 16 % 2 == 0
            return [0, 255, 0, selected == quarter ? 255 : 0]
        }
    }

    private func uniform(alpha: UInt8) -> [UInt8] { Array(repeating: [UInt8(0), UInt8(255), UInt8(0), alpha], count: 256).flatMap { $0 } }

    private func sample(_ texture: any MTLTexture, layer: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixels, bytesPerRow: 4, bytesPerImage: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 4, slice: layer)
        return pixels
    }

    private func target(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func image(
        _ renderer: MetalRenderer, _ texture: any MTLTexture, materials: MaterialLibrary, path: String, layer: Int, cutout: Bool,
        revision: UInt64, animated: Bool = false
    ) async throws -> [UInt8] {
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        await renderer.invalidate([address], documentRevision: revision - 1)
        let material = SurfaceMaterial(alpha: cutout ? .cutout : .blend, mipmapped: true)
        let points = ModelGeometry.points(4, lo: .zero, hi: .init(repeating: 1))
        let face = SurfaceFace(points: points, uv: uv, texture: layer, color: .init(0.6, 0.8, 0.4, 1), material: material)
        let mesh = SurfaceMesh(faces: [face], limitations: [])
        var packet = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        if path == "terrain" {
            let quad = TerrainQuad(
                position: RenderPackPosition(0, 0, 0), surface: UInt32(layer) | 4 << 16 | (cutout ? 0 : 6) << 19,
                tint: 0xff66_cc99, shape: 0)
            if cutout {
                packet = TerrainPacket(
                    address: address, opaque: [quad], translucent: [], minimumY: 0, maximumY: 1,
                    sourceFingerprint: 0, approximateStates: [])
            } else {
                packet = TerrainPacket(
                    address: address, opaque: [], translucent: [quad], minimumY: 0, maximumY: 1,
                    sourceFingerprint: 0, approximateStates: [])
            }
        } else if path == "object" {
            packet.objects = [ObjectQuad(points: points, uv: uv, tint: 0xff66_cc99, surface: material).textured(UInt16(layer))]
        }
        _ = try await renderer.install([packet], documentRevision: revision - 1)
        let model = try SelectionModel.build(mesh, materials: materials)
        if path == "model" {
            let ready = try await renderer.prepareModel(model)
            let frame = ModelFrame(
                texture: texture, eye: .init(0.5, 0.5, -16), center: .init(0.5, 0.5, 0), aspect: 1,
                animatedTextures: animated, animatedEntities: false, time: 0)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, onFailure: { XCTFail($0) }) { done.resume() } }
            }
        } else {
            let camera = CameraSnapshot(position: .init(0.5, 0.5, -16), forward: .init(0, 0, 1), aspect: 1, inputAt: nil, orthographicSpan: 16)
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.time = 0
            frame.view.animatedTextures = animated
            frame.view.clouds = false
            frame.view.weatherMode = .clear
            frame.view.distanceFog = false
            frame.view.savedLighting = false
            if path == "preview" || path == "accepted" {
                let geometry = PreviewGeometry(vertices: model.opaque + model.overlays + model.translucent, origin: .zero, changedCells: 1)
                let ready = try await renderer.preparePreview(geometry)
                let prepared = try XCTUnwrap(ready)
                if path == "preview" { frame.preview = prepared } else { await renderer.commitPreview(prepared, revision: revision, addresses: [address]) }
            }
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
            }
            if let error { throw WorldError.invalid(error) }
        }
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }
}
