import Assets
import Meshing
import Metal
import Rendering
import Synchronization
import XCTest

@MainActor final class PreparedRenderModelTests: XCTestCase {
    func testSecondaryModelCannotReplaceTheFlightPerformanceReadout() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(
            textures: [.init(name: "red", rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 })], layers: [:])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let texture = try target(device, width: 64)
        var world = DrawableFrame(texture: texture, camera: .init(position: .init(0, 0, -2), forward: .init(0, 0, 1), aspect: 1, inputAt: nil))
        world.presentationActivity = "Flight"
        world.targetFPS = 120
        await renderer.draw(world)
        let face = SurfaceFace(
            points: [.init(1, 0, 0), .init(0, 0, 0), .init(0, 1, 0), .init(1, 1, 0)], uv: [.zero, .zero, .zero, .zero], texture: 0,
            color: .init(repeating: 1), material: .init(alpha: .opaque, singleSided: true))
        let model = try await renderer.prepareModel(SelectionModel.build(.init(faces: [face], limitations: []), materials: materials))
        var card = ModelFrame(texture: texture, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0), aspect: 1, animatedTextures: false)
        card.presentationIsPrimary = false
        card.presentationActivity = "Idle"
        card.targetFPS = 30
        let submitted = await renderer.drawModel(card, model: model)
        XCTAssertTrue(submitted)
        let profiles = await renderer.liveMetrics()
        XCTAssertEqual(profiles.first?.context.activity, "Flight")
        XCTAssertEqual(profiles.first?.context.targetFPS, 120)
        XCTAssertTrue(profiles.allSatisfy { $0.context.scene != "Model" })
        await renderer.finish()
    }

    func testCancelledPreparationDoesNotWaitForAnActiveUpload() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(
            textures: [.init(name: "red", rgba: Array(repeating: [UInt8(255), 0, 0, 255], count: 256).flatMap { $0 })], layers: [:])
        let face = SurfaceFace(
            points: [.init(1, 0, 0), .init(0, 0, 0), .init(0, 1, 0), .init(1, 1, 0)], uv: [.zero, .zero, .zero, .zero], texture: 0,
            color: .init(repeating: 1), material: .init(alpha: .opaque, singleSided: true))
        let model = try SelectionModel.build(.init(faces: [face], limitations: []), materials: materials)
        let started = expectation(description: "First model upload held")
        let release = DispatchSemaphore(value: 0)
        let allocations = Mutex(0)
        defer { release.signal() }
        let renderer = try MetalRenderer(
            device: device, materials: materials, openedAt: 0,
            modelAllocator: { vertices in
                let first = allocations.withLock {
                    $0 += 1
                    return $0 == 1
                }
                if first {
                    started.fulfill()
                    guard release.wait(timeout: .now() + 5) == .success else { return nil }
                }
                return vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
            })
        let active = Task { try await renderer.prepareModel(model) }
        await fulfillment(of: [started], timeout: 5)
        var retiredFinished = false
        let retired = Task {
            do {
                _ = try await renderer.prepareModel(model)
                XCTFail("A cancelled preparation must not upload")
            } catch is CancellationError { retiredFinished = true } catch { XCTFail(error.localizedDescription) }
        }
        retired.cancel()
        for _ in 0..<100 where !retiredFinished { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(retiredFinished, "Cancellation must finish while the unrelated upload is still held")
        release.signal()
        _ = try await active.value
        await retired.value
        XCTAssertEqual(allocations.withLock { $0 }, 1)
        _ = try await renderer.prepareModel(model)
        XCTAssertEqual(allocations.withLock { $0 }, 2)
        await renderer.finish()
    }

    func testIndependentHandlesKeepTheirModelAlphaAndDepthAcrossAlternatingDraws() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let red: [UInt8] = Array(repeating: [255, 0, 0, 255], count: 256).flatMap { $0 }
        let blue: [UInt8] = Array(repeating: [0, 0, 255, 255], count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [.init(name: "red", rgba: red), .init(name: "blue", rgba: blue)], layers: [:])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        func selection(_ texture: Int) throws -> SelectionModel {
            let face = SurfaceFace(
                points: [.init(1, 0, 0), .init(0, 0, 0), .init(0, 1, 0), .init(1, 1, 0)], uv: [.zero, .zero, .zero, .zero], texture: texture,
                color: .init(repeating: 1), material: .init(alpha: .opaque, singleSided: true))
            return try SelectionModel.build(.init(faces: [face], limitations: []), materials: materials)
        }
        let first = try selection(0)
        let second = try selection(1)
        let redModel = try await renderer.prepareModel(first)
        let blueModel = try await renderer.prepareModel(second)
        let narrow = try target(device, width: 64)
        let wide = try target(device, width: 96)
        for index in 0..<6 {
            let isRed = index % 2 == 0
            let target = isRed ? narrow : wide
            let model = isRed ? redModel : blueModel
            let frame = ModelFrame(
                texture: target, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0), aspect: Float(target.width) / 64,
                animatedTextures: false, transparentBackground: isRed)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    let submitted = await renderer.drawModel(frame, model: model, onFailure: { XCTFail($0) }) { done.resume() }
                    XCTAssertTrue(submitted)
                }
            }
            let pixels = read(target)
            let center = (target.width / 2 + 32 * target.width) * 4
            XCTAssertEqual(pixels[3], isRed ? 0 : 255)
            if isRed { XCTAssertTrue(pixels.prefix(4).allSatisfy { $0 == 0 }) }
            XCTAssertEqual(pixels[center + 3], 255)
            XCTAssertGreaterThan(pixels[center + (isRed ? 2 : 0)], 240)
            XCTAssertLessThan(pixels[center + (isRed ? 0 : 2)], 10)
        }
        let allocations = await renderer.modelDepthAllocations
        XCTAssertEqual(allocations, 2)
        XCTAssertEqual(redModel.byteCount, 6 * MemoryLayout<PreviewVertex>.stride)
        await renderer.finish()
        let stopped = await renderer.drawModel(.init(texture: narrow, eye: .init(0.5, 0.5, -2), center: .init(0.5, 0.5, 0), aspect: 1), model: redModel)
        XCTAssertFalse(stopped)
    }

    private func target(_ device: any MTLDevice, width: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return pixels
    }
}
