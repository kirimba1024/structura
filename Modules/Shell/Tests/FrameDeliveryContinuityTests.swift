import AppKit
import Assets
import Meshing
import Metal
import PixelUI
import Rendering
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Shell

extension MetalRenderer {
    fileprivate func renderWithOccupiedSlots(_ frame: DrawableFrame, behind work: DrawableFrame) async throws -> FrameRenderResult {
        for _ in 0..<RenderingResources.frameSlots { draw(work) }
        return try await renderIfSlotAvailable(frame)
    }

    fileprivate func rejectFrameBehindSubmittedFrames(
        _ frame: DrawableFrame, behind work: DrawableFrame, requests: Int = 1, completed: @escaping @Sendable (String?) -> Void
    ) -> String? {
        let rejected = Mutex<String?>(nil)
        for _ in 0..<RenderingResources.frameSlots {
            draw(work) { _, error in completed(error) }
        }
        for _ in 0..<requests { draw(frame) { _, error in rejected.withLock { $0 = error } } }
        return rejected.withLock { $0 }
    }
}

@MainActor final class FrameDeliveryContinuityTests: XCTestCase {
    func testBusyEncodingCoalescesRequestsAndCannotLoseTheNextFrame() {
        var gate = MetalFrameGate()
        XCTAssertTrue(gate.begin())
        for _ in 0..<20 { XCTAssertFalse(gate.begin()) }
        XCTAssertTrue(gate.finish())
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.finish())
        XCTAssertTrue(gate.begin())
        XCTAssertEqual(gate.takeMissedRequests(), 20)
        XCTAssertEqual(gate.takeMissedRequests(), 0)
        XCTAssertFalse(gate.begin())
        XCTAssertTrue(gate.finish())
        XCTAssertTrue(gate.begin())
        XCTAssertEqual(gate.takeMissedRequests(), 1)
        XCTAssertFalse(gate.finish())
    }

    func testBrushOutlineReadinessIsReportedOnlyWhenTheBufferChanges() async throws {
        let (renderer, _) = try fixture()
        let first = BrushSettings(width: 5, shape: .sphere)
        let second = BrushSettings(width: 2, shape: .box)
        let results = [
            await renderer.prepareBrush(first), await renderer.prepareBrush(first),
            await renderer.prepareBrush(second), await renderer.prepareBrush(second), await renderer.prepareBrush(first),
        ]
        XCTAssertEqual(results, [true, false, true, false, true])
        await renderer.finish()
    }

    func testRejectedBackdropRemainsRetryableAfterGPUSlotsBecomeFree() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let session = fixture.session
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(session.editing)
        let renderer = try XCTUnwrap(session.renderer)
        if let coordinator = session.coordinator { await coordinator.finish(flushCache: false) }
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        session.startSelecting()
        session.openDataEditor(entities: true)
        await editing.waitForDataChange()
        session.viewOptions.animatedTextures = false
        session.viewOptions.clouds = false
        session.viewOptions.weatherMode = .clear
        XCTAssertFalse(session.showsScene)
        let view = MetalViewport(session: session)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        XCTAssertEqual(view.frameActivity, .onDemand)
        let target = try SceneCapture.texture(in: session, width: 64, height: 40)
        let earlierTarget = try SceneCapture.texture(in: session, width: 64, height: 40)
        let camera = CameraSnapshot(position: SIMD3(2, 3, -4), forward: SIMD3(0, 0, 1), aspect: 1.6, inputAt: nil)
        let pending = try XCTUnwrap(view.presentationFrame(texture: target, camera: camera))
        XCTAssertNil(view.presentationFrame(texture: target, camera: camera))
        var work = DrawableFrame(texture: earlierTarget, camera: camera, view: session.sceneViewOptions)
        work.presentationIsPrimary = false
        let finished = expectation(description: "Earlier GPU frames complete")
        finished.expectedFulfillmentCount = RenderingResources.frameSlots
        let failure = Mutex<String?>(nil)
        let refusal = await renderer.rejectFrameBehindSubmittedFrames(pending, behind: work) { error in
            if let error { failure.withLock { $0 = error } }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(failure.withLock { $0 })
        XCTAssertEqual(refusal, "Renderer unavailable")
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        var retry = view.presentationFrame(texture: target, camera: camera)
        while retry == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
            retry = view.presentationFrame(texture: target, camera: camera)
        }
        if let retry {
            let error = await submit(retry, to: renderer)
            XCTAssertNil(error)
            XCTAssertNil(view.presentationFrame(texture: target, camera: camera))
        }
        let fresh = MetalViewport(session: session)
        fresh.frame = view.frame
        let control = try XCTUnwrap(fresh.presentationFrame(texture: target, camera: camera))
        let controlError = await submit(control, to: renderer)
        await session.shutdown()
        XCTAssertNil(controlError)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertNotNil(retry)
    }

    func testBusyRendererRequestsOneRetryAndStillReleasesEachSubmission() async throws {
        let (renderer, work) = try fixture()
        let retries = Mutex(0)
        let encoded = Mutex(0)
        let requests = 20
        var pending = work
        pending.retry = DrawableFrame.Retry(owner: ObjectIdentifier(self)) { retries.withLock { $0 += 1 } }
        pending.encoded = { encoded.withLock { $0 += 1 } }
        let finished = expectation(description: "GPU slots return")
        finished.expectedFulfillmentCount = RenderingResources.frameSlots
        let failure = Mutex<String?>(nil)
        let refusal = await renderer.rejectFrameBehindSubmittedFrames(pending, behind: work, requests: requests) { error in
            if let error { failure.withLock { $0 = error } }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(failure.withLock { $0 })
        XCTAssertEqual(refusal, "Renderer unavailable")
        XCTAssertEqual(retries.withLock { $0 }, 1)
        XCTAssertEqual(encoded.withLock { $0 }, requests)
        let error = await submit(pending, to: renderer)
        await renderer.finish()
        XCTAssertNil(error)
        XCTAssertEqual(retries.withLock { $0 }, 1)
        XCTAssertEqual(encoded.withLock { $0 }, requests + 1)
    }

    func testMapRenderReportsDeferralUntilAFreshFrameCompletes() async throws {
        let (renderer, work) = try fixture()
        let redraw = expectation(description: "A slot is ready for a fresh map frame")
        let encoded = Mutex(0)
        var pending = work
        pending.retry = DrawableFrame.Retry(owner: ObjectIdentifier(self)) { redraw.fulfill() }
        pending.encoded = { encoded.withLock { $0 += 1 } }
        let deferred = try await renderer.renderWithOccupiedSlots(pending, behind: work)
        XCTAssertEqual(deferred, .deferred)
        XCTAssertEqual(encoded.withLock { $0 }, 1)
        await fulfillment(of: [redraw], timeout: 5)
        let completed = try await renderer.renderIfSlotAvailable(pending)
        XCTAssertEqual(completed, .completed)
        XCTAssertEqual(encoded.withLock { $0 }, 2)
        await renderer.finish()
    }

    func testStoppedRendererReleasesTheSubmissionWithoutRequestingRetries() async throws {
        let (renderer, frame) = try fixture()
        await renderer.finish()
        let retries = Mutex(0)
        let encoded = Mutex(0)
        var pending = frame
        pending.retry = DrawableFrame.Retry(owner: ObjectIdentifier(self)) { retries.withLock { $0 += 1 } }
        pending.encoded = { encoded.withLock { $0 += 1 } }
        let error = await submit(pending, to: renderer)
        XCTAssertNotNil(error)
        XCTAssertEqual(retries.withLock { $0 }, 0)
        XCTAssertEqual(encoded.withLock { $0 }, 1)
    }

    private func fixture() throws -> (MetalRenderer, DrawableFrame) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "white", rgba: Array(repeating: 255, count: 1024))], layers: ["white": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 40, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var frame = DrawableFrame(
            texture: target, camera: CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 1.6, inputAt: nil))
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        return (renderer, frame)
    }

    private func submit(_ frame: DrawableFrame, to renderer: MetalRenderer) async -> String? {
        await withCheckedContinuation { done in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
    }
}
