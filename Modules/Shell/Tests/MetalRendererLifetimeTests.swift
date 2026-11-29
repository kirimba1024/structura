import Assets
import Foundation
import Meshing
import Metal
import RenderStyle
import Rendering
import Synchronization
import WorldModel
import XCTest

@MainActor final class MetalRendererLifetimeTests: XCTestCase {
    func testRetiringRendererDrainsItsGPUWorkWhileReplacementRenders() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let retiringQueue = try XCTUnwrap(device.makeCommandQueue())
        let retiring = try await fixture(device, color: [255, 0, 0, 255], queue: retiringQueue)
        let current = try await fixture(device, color: [0, 255, 0, 255])
        let gate = try XCTUnwrap(device.makeSharedEvent())
        let blocked = try XCTUnwrap(retiringQueue.makeCommandBuffer())
        blocked.encodeWaitForEvent(gate, value: 1)
        blocked.commit()
        defer { if gate.signaledValue < 1 { gate.signaledValue = 1 } }

        let retiredFrame = expectation(description: "Accepted frame completed on the retiring renderer")
        let retired = expectation(description: "Retiring renderer drained its GPU work")
        let retiringResults = Mutex<[String?]>([])
        let finished = Mutex(false)
        await retiring.renderer.draw(retiring.frame) { _, error in
            retiringResults.withLock { $0.append(error) }
            retiredFrame.fulfill()
        }
        let queued = try await retiring.renderer.reportedInFlightFrames()
        XCTAssertEqual(queued, 1)
        _ = await retiring.renderer.retain([], revision: 2)
        let retainedBytes = await retiring.renderer.bytes
        XCTAssertEqual(retainedBytes, 0)

        Task {
            await retiring.renderer.finish()
            finished.withLock { $0 = true }
            retired.fulfill()
        }
        let limit = ContinuousClock.now.advanced(by: .seconds(5))
        while try await retiring.renderer.install([], documentRevision: 2) != nil {
            guard ContinuousClock.now < limit else {
                XCTFail("Retiring renderer is still accepting terrain installations")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        let refused = Mutex<[String?]>([])
        await retiring.renderer.draw(retiring.frame) { _, error in refused.withLock { $0.append(error) } }
        XCTAssertEqual(refused.withLock { $0 }, ["Renderer unavailable"])
        let beforeRetirement = try await pixels(current.frame, renderer: current.renderer)
        XCTAssertEqual(center(beforeRetirement), [0, 255, 0, 255])
        let waiting = try await retiring.renderer.reportedInFlightFrames()
        XCTAssertEqual(waiting, 1)
        XCTAssertTrue(retiringResults.withLock { $0.isEmpty })
        XCTAssertFalse(finished.withLock { $0 })

        gate.signaledValue = 1
        await fulfillment(of: [retiredFrame, retired], timeout: 5)
        XCTAssertEqual(retiringResults.withLock { $0 }, [nil])
        XCTAssertTrue(finished.withLock { $0 })
        let drained = try await retiring.renderer.reportedInFlightFrames()
        XCTAssertEqual(drained, 0)
        if retiringResults.withLock({ $0 == [nil] }) {
            XCTAssertEqual(center(SceneCapture.pixels(retiring.frame.texture)), [0, 0, 255, 255])
        }

        let replacement = try SceneCapture.texture(device: device, width: 64, height: 64)
        let nextFrame = DrawableFrame(texture: replacement, camera: current.frame.camera, view: current.frame.view)
        let afterRetirement = try await pixels(nextFrame, renderer: current.renderer)
        XCTAssertEqual(afterRetirement, beforeRetirement)
        XCTAssertEqual(SceneCapture.pixels(current.frame.texture), beforeRetirement)
        await current.renderer.finish()
    }

    private func fixture(
        _ device: any MTLDevice, color: [UInt8], queue: (any MTLCommandQueue)? = nil
    ) async throws -> (renderer: MetalRenderer, frame: DrawableFrame) {
        let tile = TexturePixels(name: "fixture", rgba: (0..<TexturePixels.pixelCount).flatMap { _ in color })
        let materials = MaterialLibrary(textures: [tile], layers: ["fixture": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, commandQueue: queue)
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        let face = TerrainQuad(position: RenderPackPosition(0, 0, 0), surface: 4 << 16, tint: 0xffffff, shape: 0)
        let packet = TerrainPacket(address: address, opaque: [face], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [])
        let receipt = try await renderer.install([packet], documentRevision: 1)
        XCTAssertEqual(receipt, 1)
        let texture = try SceneCapture.texture(device: device, width: 64, height: 64)
        let camera = CameraSnapshot(position: .init(0.5, 0.5, -3), forward: .init(0, 0, 1), aspect: 1, inputAt: nil)
        let view = ViewOptions(faceShading: false, ambientOcclusion: false, animatedTextures: false, fluidFog: false, showsCreatures: false)
        return (renderer, DrawableFrame(texture: texture, camera: camera, view: view))
    }

    private func pixels(_ frame: DrawableFrame, renderer: MetalRenderer) async throws -> [UInt8] {
        let completed = expectation(description: "Replacement renderer completed a frame")
        let results = Mutex<[String?]>([])
        await renderer.draw(frame) { _, error in
            results.withLock { $0.append(error) }
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 5)
        let callbacks = results.withLock { $0 }
        XCTAssertEqual(callbacks.count, 1)
        if let error = try XCTUnwrap(callbacks.first) { throw WorldError.invalid(error) }
        return SceneCapture.pixels(frame.texture)
    }

    private func center(_ pixels: [UInt8]) -> [UInt8] {
        let offset = (32 * 64 + 32) * 4
        return Array(pixels[offset..<(offset + 4)])
    }
}

extension MetalRenderer {
    fileprivate func reportedInFlightFrames() async throws -> Int {
        let data = await report()
        let report = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try XCTUnwrap(report?["gpu_in_flight"] as? Int)
    }
}
