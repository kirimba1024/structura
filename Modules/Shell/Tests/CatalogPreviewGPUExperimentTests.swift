import Analysis
import Assets
import Concurrency
import DataUI
import Foundation
import Meshing
import Metal
import Minecraft
import Rendering
import Synchronization
import TestSupport
import WorldModel
import XCTest

@MainActor final class CatalogPreviewGPUExperimentTests: XCTestCase {
    func testExistingModelRendererPreparationAndOneOffscreenTurn() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        var created: MetalRenderer?
        try await benchmark.measure(
            "catalog-gpu-new-renderer", fixture: materials.fingerprint, units: 1, cache: "new-renderer-warm-driver", budget: 5000,
            viewport: "none-renderer-resources",
            operation: { created = try MetalRenderer(device: device, materials: materials, openedAt: 0) },
            verify: { _ in XCTAssertNotNil(created) },
            cleanup: {
                await created?.finish()
                created = nil
            })
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        for (id, kind, side) in [("minecraft:oak_stairs", "block", 128), ("minecraft:pig", "entity", 128), ("minecraft:pig", "entity", 64)] {
            let fixture = materials.fingerprint + Data("gpu-catalog-v1:\(id):\(kind):\(side):72-turn-frames:120ms-hover-delay".utf8)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: side, height: side, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            var model: SelectionModel?
            var ready: RenderModel?
            try await benchmark.measure(
                "catalog-gpu-\(id.split(separator: ":").last!)-\(side)-first-frame", fixture: fixture, units: 1, cache: "shared-renderer",
                budget: 5000, viewport: "\(side)x\(side) offscreen",
                operation: {
                    try await Task.sleep(for: .milliseconds(120))
                    model = try await WorkPool.inventory.runCancellable { check in
                        guard let mesh = try ResourcePreview.mesh(id, kind: kind, materials: materials, dataVersion: MinecraftTarget.dataVersion) else {
                            throw WorldError.invalid("The experiment requires a supported model")
                        }
                        return try SelectionModel.build(mesh, materials: materials, check: check)
                    }
                    let value = try XCTUnwrap(model)
                    ready = try await renderer.prepareModel(value)
                    try await self.draw(value, ready: XCTUnwrap(ready), texture: texture, renderer: renderer, angle: 35)
                },
                verify: { _ in
                    XCTAssertGreaterThan(try XCTUnwrap(model).faces, 0)
                    try self.verifyPixels(texture)
                },
                counters: { ["prepared_model_bytes": ready?.byteCount ?? 0, "target_texture_bytes": texture.allocatedSize, "hover_debounce_ms": 120] })
            let value = try XCTUnwrap(model)
            let prepared = try XCTUnwrap(ready)
            try await benchmark.measure(
                "catalog-gpu-\(id.split(separator: ":").last!)-\(side)-one-turn", fixture: fixture, units: 72, cache: "prepared-model",
                budget: 5000, viewport: "\(side)x\(side) offscreen",
                operation: {
                    for frame in 0..<72 { try await self.draw(value, ready: prepared, texture: texture, renderer: renderer, angle: 35 + Double(frame) * 5) }
                }, verify: { _ in try self.verifyPixels(texture) },
                counters: { ["frames": 72, "prepared_model_bytes": prepared.byteCount, "target_texture_bytes": texture.allocatedSize] })
        }
        let report = await renderer.report()
        try report.write(to: benchmark.directory.appendingPathComponent("gpu-runtime.json"))
        await renderer.finish()
    }

    private func draw(_ model: SelectionModel, ready: RenderModel, texture: any MTLTexture, renderer: MetalRenderer, angle: Double) async throws {
        let orbit = ModelOrbit(azimuth: angle)
        var frame = ModelFrame(
            texture: texture, eye: orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: 1, projectionTangent: CameraSnapshot.tangent),
            center: model.center, aspect: 1, animatedTextures: false, animatedEntities: false, time: 0, transparentBackground: true)
        frame.presentationIsPrimary = false
        frame.presentationState = "Catalog experiment offscreen"
        frame.presentationActivity = "animation"
        frame.targetFPS = 15
        let captured = frame
        let errors = Mutex<[String]>([])
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.drawModel(captured, model: ready, onFailure: { error in errors.withLock { $0.append(error) } }, completion: { done.resume() })
            }
        }
        if let error = errors.withLock({ $0.first }) { throw WorldError.invalid(error) }
    }

    private func verifyPixels(_ texture: any MTLTexture) throws {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 })
    }
}
