import AppKit
import Assets
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Shell

extension MetalRenderer {
    fileprivate func renderIsometricBehindBusySlots(_ frame: DrawableFrame, earlier: DrawableFrame) async -> String? {
        for _ in 0..<RenderingResources.frameSlots { draw(earlier) }
        do {
            try await renderTexture(frame)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

@MainActor final class IsometricImageCacheTests: XCTestCase {
    func testAfterBusyGPUTheMapPublishesOneReplacementAndRetiresTheOldNavigationSource() async throws {
        let fixture = try await scene()
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        let earlier = DrawableFrame(texture: try texture(fixture.device), camera: IsometricMetalView.camera(region))
        var issues: [String] = []
        let view = IsometricDisplayProbe(
            reportIssue: { issues.append($0) },
            renderTerrain: { renderer, frame in await renderer.renderIsometricBehindBusySlots(frame, earlier: earlier) })
        view.drawableSize = CGSize(width: 128, height: 96)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        let original = try await pixels(view, device: fixture.device)
        XCTAssertGreaterThan(Set(original).count, 2)
        XCTAssertEqual(view.terrainDraws, 1)
        XCTAssertTrue(issues.isEmpty)

        view.invalidations = 0
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: true, revision: 0, progress: 1)
        XCTAssertEqual(view.invalidations, 0)
        await view.waitUntilIdle()
        XCTAssertEqual(view.terrainDraws, 2)
        XCTAssertEqual(view.invalidations, 1)
        XCTAssertTrue(issues.isEmpty)

        let navigation = MapIsometricNavigation()
        navigation.presentedRegion = region
        view.didPresent = { navigation.presentedRegion = $0 }
        let point = CGPoint(x: 64, y: 48)
        XCTAssertNotNil(navigation.ray(at: point, size: view.drawableSize))
        view.update(renderer: nil, region: region, entityKeys: nil, grid: true, revision: 0, progress: 1)
        XCTAssertNil(navigation.ray(at: point, size: view.drawableSize))
        XCTAssertNil(view.cachedRegion)
        await fixture.renderer.finish()
    }

    func testReturningToTheExactCachedViewAvoidsAnotherTerrainFrame() async throws {
        let fixture = try await scene()
        let view = IsometricMetalView()
        view.drawableSize = CGSize(width: 128, height: 96)
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        let original = try await pixels(view, device: fixture.device)
        let shifted = IsometricMapRegion(center: region.panned(SIMD2(0.05, 0)), span: region.span, aspect: region.aspect)
        view.update(renderer: fixture.renderer, region: shifted, entityKeys: nil, grid: false, revision: 0, progress: 1)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        let returned = try await pixels(view, device: fixture.device)
        XCTAssertEqual(returned, original)
        XCTAssertEqual(view.terrainDraws, 1)
        XCTAssertEqual(view.textureAllocations, 1)
        await fixture.renderer.finish()
    }

    func testZoomOutKeepsThePresentedFrameUntilTheLargerImageIsReady() async throws {
        let fixture = try await scene()
        let gate = IsometricImageRenderGate()
        let view = IsometricMetalView(renderTerrain: { renderer, frame in
            _ = await gate.enter()
            return await IsometricMetalView.renderTerrain(renderer, frame)
        })
        view.drawableSize = CGSize(width: 128, height: 96)
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        let original = try await pixels(view, device: fixture.device)
        let target = try texture(fixture.device)
        try original.withUnsafeBytes { bytes in
            target.replace(region: MTLRegionMake2D(0, 0, 128, 96), mipmapLevel: 0, withBytes: try XCTUnwrap(bytes.baseAddress), bytesPerRow: 128 * 4)
        }
        await gate.pause()
        let zoomed = region.zoomed(by: 0.25, at: SIMD2(0.8, 0.2))
        view.update(renderer: fixture.renderer, region: zoomed, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await gate.waitUntilEntered()
        let command = try XCTUnwrap(fixture.device.makeCommandQueue()?.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = view.clearColor
        XCTAssertFalse(view.encodeImage(descriptor: pass, command: command))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            command.addCompletedHandler { completed in
                XCTAssertNil(completed.error)
                done.resume()
            }
            command.commit()
        }
        XCTAssertEqual(read(target), original)
        await gate.release()
        await view.waitUntilIdle()
        let ready = try await pixels(view, device: fixture.device)
        XCTAssertNotEqual(ready, original)
        XCTAssertEqual(view.region, zoomed)
        XCTAssertEqual(view.cachedRegion, IsometricImageLayout(region: zoomed, viewport: SIMD2(128, 96))?.region)
        XCTAssertEqual(view.terrainDraws, 2)
        XCTAssertEqual(view.textureAllocations, 2)
        await fixture.renderer.finish()
    }

    func testReturningDuringRefinementKeepsTheAlreadyExactImage() async throws {
        for fails in [false, true] {
            let fixture = try await scene()
            let gate = IsometricImageRenderGate()
            var issues: [String] = []
            let view = IsometricMetalView(
                reportIssue: { issues.append($0) },
                renderTerrain: { renderer, frame in
                    if let error = await gate.enter() { return error }
                    return await IsometricMetalView.renderTerrain(renderer, frame)
                })
            view.drawableSize = CGSize(width: 128, height: 96)
            let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
            view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
            await view.waitUntilIdle()
            let original = try await pixels(view, device: fixture.device)
            await gate.pause(error: fails ? "obsolete navigation failure" : nil)
            let shifted = IsometricMapRegion(center: region.panned(SIMD2(0.05, 0)), span: region.span, aspect: region.aspect)
            view.update(renderer: fixture.renderer, region: shifted, entityKeys: nil, grid: false, revision: 0, progress: 1)
            await gate.waitUntilEntered()
            view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
            await gate.release()
            await view.waitUntilIdle()
            let returned = try await pixels(view, device: fixture.device)
            XCTAssertEqual(returned, original)
            XCTAssertTrue(issues.isEmpty)
            XCTAssertEqual(view.cachedRegion?.center, region.center)
            XCTAssertEqual(view.terrainDraws, 2)
            await fixture.renderer.finish()
        }
    }

    func testClosingCancelsPendingRefinementAndReopeningReusesTheImage() async throws {
        let fixture = try await scene()
        let view = IsometricMetalView()
        view.drawableSize = CGSize(width: 128, height: 96)
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        let original = try await pixels(view, device: fixture.device)
        let shifted = IsometricMapRegion(center: region.panned(SIMD2(0.05, 0)), span: region.span, aspect: region.aspect)
        view.update(renderer: fixture.renderer, region: shifted, entityKeys: nil, grid: false, revision: 0, progress: 1)
        let refinement = try XCTUnwrap(view.imageTask)
        view.setActive(false)
        XCTAssertTrue(refinement.isCancelled)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        view.setActive(true)
        await refinement.value
        await view.waitUntilIdle()
        let reopened = try await pixels(view, device: fixture.device)
        XCTAssertEqual(reopened, original)
        XCTAssertEqual(view.terrainDraws, 1)
        XCTAssertEqual(view.textureAllocations, 1)
        await fixture.renderer.finish()
    }

    func testClosingRejectsTheInFlightResultAndItsError() async throws {
        let fixture = try await scene()
        let gate = IsometricImageRenderGate()
        var issues: [String] = []
        await gate.pause(error: "late frame failure")
        let view = IsometricMetalView(reportIssue: { issues.append($0) }, renderTerrain: { _, _ in await gate.enter() })
        view.drawableSize = CGSize(width: 128, height: 96)
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await gate.waitUntilEntered()
        view.setActive(false)
        await gate.release()
        await view.waitUntilIdle()
        XCTAssertNil(view.cachedRegion)
        XCTAssertTrue(issues.isEmpty)
        XCTAssertEqual(view.terrainDraws, 1)
        await fixture.renderer.finish()
    }

    func testClosingRejectsTheInFlightImageAndReopeningBuildsTheCurrentView() async throws {
        let fixture = try await scene()
        let gate = IsometricImageRenderGate()
        await gate.pause()
        let view = IsometricMetalView(renderTerrain: { renderer, frame in
            _ = await gate.enter()
            return await IsometricMetalView.renderTerrain(renderer, frame)
        })
        view.drawableSize = CGSize(width: 128, height: 96)
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await gate.waitUntilEntered()
        view.setActive(false)
        await gate.release()
        await view.waitUntilIdle()
        XCTAssertNil(view.cachedRegion)
        view.setActive(true)
        await view.waitUntilIdle()
        XCTAssertEqual(view.cachedRegion?.center, region.center)
        XCTAssertEqual(view.terrainDraws, 2)
        XCTAssertEqual(view.textureAllocations, 1)
        await fixture.renderer.finish()
    }

    func testLateContentFailureIsIgnoredAndOnlyTheLatestRequestIsRenderedNext() async throws {
        let fixture = try await scene()
        let gate = IsometricImageRenderGate()
        var issues: [String] = []
        let view = IsometricMetalView(
            reportIssue: { issues.append($0) },
            renderTerrain: { renderer, frame in
                if let error = await gate.enter() { return error }
                return await IsometricMetalView.renderTerrain(renderer, frame)
            })
        view.drawableSize = CGSize(width: 128, height: 96)
        let region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        await gate.pause(error: "obsolete content failure")
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1, contentRevision: 1)
        await gate.waitUntilEntered()
        var latest = region
        for step in 2...20 {
            latest = IsometricMapRegion(center: SIMD3(8 + Double(step) / 20, 8, 8), span: 40, aspect: 4 / 3)
            view.update(renderer: fixture.renderer, region: latest, entityKeys: nil, grid: false, revision: 0, progress: 1, contentRevision: UInt64(step))
        }
        await gate.release()
        await view.waitUntilIdle()
        XCTAssertTrue(issues.isEmpty)
        XCTAssertEqual(view.cachedRegion?.center, latest.center)
        XCTAssertEqual(view.terrainDraws, 3)
        XCTAssertEqual(view.textureAllocations, 2)
        await fixture.renderer.finish()
    }

    func testNavigationReusesTheImageAndLateMeshUpdatesReuseTwoTextures() async throws {
        let fixture = try await scene()
        let view = IsometricMetalView()
        view.drawableSize = CGSize(width: 128, height: 96)
        var region = IsometricMapRegion(center: SIMD3(8, 8, 8), span: 40, aspect: 4 / 3)
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
        await view.waitUntilIdle()
        XCTAssertEqual(view.terrainDraws, 1)
        XCTAssertEqual(view.textureAllocations, 1)
        for step in 0..<240 {
            region = IsometricMapRegion(center: SIMD3(8 + Double(step) / 240, 8, 8), span: 40, aspect: 4 / 3)
            view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
            if step.isMultiple(of: 10) { try await Task.sleep(for: .milliseconds(10)) }
        }
        XCTAssertEqual(view.terrainDraws, 1)
        let moving = try await pixels(view, device: fixture.device)
        XCTAssertEqual(view.terrainDraws, 1)
        await view.waitUntilIdle()
        XCTAssertEqual(view.terrainDraws, 2)
        XCTAssertEqual(view.textureAllocations, 2)
        let before = try await pixels(view, device: fixture.device)
        XCTAssertNotEqual(moving, [])
        let air = ChunkColumn(address: fixture.column.address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 1)
        _ = try await fixture.renderer.install(TerrainMesher.build(air, neighbors: [:], materials: fixture.materials))
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1, contentRevision: 1)
        await view.waitUntilIdle()
        let empty = try await pixels(view, device: fixture.device)
        XCTAssertNotEqual(empty, before)
        XCTAssertEqual(view.terrainDraws, 3)
        XCTAssertEqual(view.textureAllocations, 2)
        _ = try await fixture.renderer.install(TerrainMesher.build(fixture.column, neighbors: [:], materials: fixture.materials))
        view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1, contentRevision: 2)
        await view.waitUntilIdle()
        let restored = try await pixels(view, device: fixture.device)
        XCTAssertEqual(restored, before)
        XCTAssertEqual(view.textureAllocations, 2)
        await fixture.renderer.finish()
    }

    func testCachedTerrainMatchesTheDirectFrameAfterPanZoomAndTurn() async throws {
        let fixture = try await scene()
        let view = IsometricMetalView()
        view.drawableSize = CGSize(width: 128, height: 96)
        for turn in 0..<4 {
            let region = IsometricMapRegion(center: SIMD3(8.25, 8, 8.5), span: 36, turn: turn, aspect: 4 / 3)
            view.update(renderer: fixture.renderer, region: region, entityKeys: nil, grid: false, revision: 0, progress: 1)
            await view.waitUntilIdle()
            let cached = try await pixels(view, device: fixture.device)
            let target = try texture(fixture.device)
            let frame = try XCTUnwrap(view.sceneFrame(texture: target))
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task {
                    await fixture.renderer.draw(frame) { _, error in
                        XCTAssertNil(error)
                        done.resume()
                    }
                }
            }
            let direct = read(target)
            XCTAssertLessThanOrEqual(zip(cached, direct).map { abs(Int($0) - Int($1)) }.max() ?? 0, 2)
        }
        await fixture.renderer.finish()
    }

    private func scene() async throws -> (device: any MTLDevice, renderer: MetalRenderer, column: ChunkColumn, materials: MaterialLibrary) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let column = ChunkColumn(
            address: ColumnAddress(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [stone], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install(TerrainMesher.build(column, neighbors: [:], materials: materials))
        return (device, renderer, column, materials)
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func pixels(_ view: IsometricMetalView, device: any MTLDevice) async throws -> [UInt8] {
        let target = try texture(device)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = view.clearColor
        XCTAssertTrue(view.encodeImage(descriptor: pass, command: command))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            command.addCompletedHandler { completed in
                XCTAssertNil(completed.error)
                done.resume()
            }
            command.commit()
        }
        return read(target)
    }

    private func read(_ texture: any MTLTexture) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&result, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return result
    }
}

@MainActor private final class IsometricDisplayProbe: IsometricMetalView {
    var invalidations = 0

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        invalidations += 1
        super.setNeedsDisplay(invalidRect)
    }
}

private actor IsometricImageRenderGate {
    private var paused = false
    private var error: String?
    private var pending: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?

    func pause(error: String? = nil) {
        paused = true
        self.error = error
    }
    func enter() async -> String? {
        guard paused else { return nil }
        paused = false
        let error = error
        await withCheckedContinuation {
            pending = $0
            arrival?.resume()
            arrival = nil
        }
        return error
    }
    func waitUntilEntered() async {
        guard pending == nil else { return }
        await withCheckedContinuation { arrival = $0 }
    }
    func release() {
        pending?.resume()
        pending = nil
    }
}
