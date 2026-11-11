import Analysis
import Assets
import Foundation
import Meshing
import Metal
import RenderStyle
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class NativeHurtPreviewTests: XCTestCase {
    private let nativeOverlay = UInt32(bitPattern: -1_308_622_593)
    private let uv: [SIMD2<Float>] = [.init(0, 1), .init(0, 0), .init(1, 0), .init(1, 1)]

    func testNativeHurtIncludesTheFirstTickAndStaysConstantUntilTenTicks() {
        let mix = Float(255 - (nativeOverlay >> 24)) / 255
        XCTAssertEqual(ModelPlayback.hurtDuration, 10.0 / 20)
        for progress in [Float(0), 0.05, 0.25, 0.5, 0.95, Float(1).nextDown] {
            XCTAssertEqual(ModelReaction(progress: progress).flash, mix, accuracy: 0.000001)
        }
        let inactive: [Float?] = [nil, -0.1, 1, 2, Float.nan, Float.infinity, -Float.infinity]
        for progress in inactive {
            XCTAssertEqual(ModelReaction(progress: progress).flash, 0)
        }
    }

    func testModelPixelsMatchNativeOverlayWithoutMovingOrFillingCutouts() async throws {
        let fixture = try makeRenderer(side: 128)
        let renderer = fixture.renderer
        let texture = fixture.texture
        let positions = points()
        let vertices = [0, 1, 2, 0, 2, 3].map { i in
            PreviewVertex(position: SIMD4(positions[i], Float(RenderSurfaceTwoSided)), texture: SIMD4(uv[i].x, uv[i].y, 0, 0), color: .init(repeating: 1))
        }
        let model = SelectionModel(opaque: vertices, translucent: [], center: .init(0.5, 0.5, 0), radius: 1, faces: 1)
        let ready = try await renderer.prepareModel(model)
        func image(_ progress: Float?) async throws -> [UInt8] {
            let frame = ModelFrame(
                texture: texture, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0), aspect: 1, animatedTextures: false, animatedEntities: false, time: 0,
                hurtProgress: progress)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, onFailure: { XCTFail($0) }) { done.resume() } }
            }
            return pixels(texture)
        }
        let still = try await image(nil)
        let first = try await image(0)
        let middle = try await image(0.5)
        let last = try await image(Float(1).nextDown)
        let ended = try await image(1)
        XCTAssertEqual(first, middle)
        XCTAssertEqual(middle, last)
        XCTAssertEqual(ended, still)
        var samples = Set<UInt8>()
        var changed = 0
        for offset in stride(from: 0, to: still.count, by: 4) {
            let body = still[offset] == still[offset + 1] && still[offset + 1] == still[offset + 2] && [0, 128, 255].contains(still[offset])
            if body {
                samples.insert(still[offset])
                changed += 1
                assertNative(first, original: still, offset: offset)
            } else {
                XCTAssertEqual(Array(first[offset..<offset + 4]), Array(still[offset..<offset + 4]))
            }
        }
        XCTAssertEqual(samples, Set<UInt8>([0, 128, 255]))
        XCTAssertGreaterThan(changed, 500)
        try save(first, side: texture.width, name: "native-hurt-model")
        await renderer.finish()
    }

    func testSceneOverlayPrecedesWorldLightAndLeavesOtherObjectsUntouched() async throws {
        let fixture = try makeRenderer(side: 192)
        let renderer = fixture.renderer
        let texture = fixture.texture
        let actor = ObjectQuad(points: points(), uv: uv).creature()
        let blockObject = ObjectQuad(points: points(offset: 1.5), uv: uv)
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        let packet = TerrainPacket(
            address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [],
            objects: [actor, blockObject], entityRanges: [.init(key: Data([1]), quads: 0..<1)])
        let accepted = try await renderer.install(packet)
        XCTAssertNotNil(accepted)
        let isolated = try await renderer.prepareIsolation([packet])
        let camera = CameraSnapshot(position: .init(1.25, 0.5, -3), forward: .init(0, 0, 1), aspect: 1, inputAt: nil)
        var completionMS = [Double]()
        func image(_ progress: Float?, hidden: Bool = false, night: Bool = false) async -> [UInt8] {
            let started = ProcessInfo.processInfo.systemUptime
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.isolation = BlockSelection(.zero, .init(x: 3, y: 15, z: 0))
            frame.isolatedTerrain = isolated
            frame.view.faceShading = false
            frame.view.ambientOcclusion = false
            frame.view.showsCreatures = !hidden
            frame.view.animatedTextures = false
            frame.view.savedLighting = false
            frame.view.distanceFog = false
            if night { frame.view.dayTime = 18000 }
            frame.time = 0
            frame.hurtProgress = progress
            frame.hurtEntityKey = Data([1])
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await renderer.draw(frame) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            let value = pixels(texture)
            completionMS.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
            return value
        }
        let still = await image(nil)
        let hidden = await image(nil, hidden: true)
        let hurt = await image(0.4)
        var mask = [Int]()
        for offset in stride(from: 0, to: still.count, by: 4) {
            if Array(still[offset..<offset + 4]) != Array(hidden[offset..<offset + 4]) {
                mask.append(offset)
                assertNative(hurt, original: still, offset: offset)
            } else {
                XCTAssertEqual(Array(hurt[offset..<offset + 4]), Array(still[offset..<offset + 4]))
            }
        }
        XCTAssertGreaterThan(mask.count, 500)
        let dark = await image(nil, night: true)
        let darkHurt = await image(0.4, night: true)
        let white = mask.filter { still[$0] >= 254 && still[$0 + 1] >= 254 && still[$0 + 2] >= 254 }
        XCTAssertGreaterThan(white.count, 100)
        for offset in white {
            XCTAssertLessThanOrEqual(abs(Int(darkHurt[offset + 2]) - Int(dark[offset + 2])), 1)
            XCTAssertLessThan(darkHurt[offset], dark[offset])
            XCTAssertLessThan(darkHurt[offset + 1], dark[offset + 1])
        }
        try save(hurt, side: texture.width, name: "native-hurt-scene")
        try save(darkHurt, side: texture.width, name: "native-hurt-night")
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let reportData = await renderer.report()
            let report = try JSONSerialization.jsonObject(with: reportData)
            let value: [String: Any] = [
                "scenario": "192x192 scene, one creature and one block object; completion includes readback",
                "frame_order": ["still", "creature_hidden", "hurt", "night_still", "night_hurt"], "completion_ms": completionMS, "renderer": report,
            ]
            try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("native-hurt-cost.json"))
        }
        await renderer.finish()
    }

    private func points(offset: Float = 0) -> [SIMD3<Float>] {
        [.init(offset, 0, 0), .init(offset, 1, 0), .init(offset + 1, 1, 0), .init(offset + 1, 0, 0)]
    }

    private func makeRenderer(side: Int) throws -> (renderer: MetalRenderer, texture: any MTLTexture, materials: MaterialLibrary) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let rgba = (0..<256).flatMap { index -> [UInt8] in
            let stripe = index % 16 / 4
            let value: UInt8 = stripe == 0 ? 255 : stripe == 1 ? 128 : 0
            return [value, value, value, stripe == 3 ? 0 : 255]
        }
        let atlas = ObjectAtlas(width: 16, height: 16, pixels: rgba, tiles: [:])
        let objects = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data([1]), version: "1.21.1", creatures: [:], models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "fixture", rgba: rgba)], layers: ["fixture": 0], objects: objects)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: side, height: side, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return (renderer, try XCTUnwrap(device.makeTexture(descriptor: descriptor)), materials)
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var value = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&value, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return value
    }

    private func assertNative(_ image: [UInt8], original: [UInt8], offset: Int, file: StaticString = #filePath, line: UInt = #line) {
        let alpha = Double(nativeOverlay >> 24) / 255
        for channel in 0..<3 {
            let overlay = Double((nativeOverlay >> UInt32(channel * 8)) & 255)
            let expected = (Double(original[offset + 2 - channel]) * alpha + overlay * (1 - alpha)).rounded()
            XCTAssertEqual(Double(image[offset + 2 - channel]), expected, accuracy: 1, file: file, line: line)
        }
        XCTAssertEqual(image[offset + 3], original[offset + 3], file: file, line: line)
    }

    private func save(_ pixels: [UInt8], side: Int, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) {
            rgba[i] = pixels[i + 2]
            rgba[i + 2] = pixels[i]
        }
        try ExportImages.png(rgba, width: side, height: side).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
