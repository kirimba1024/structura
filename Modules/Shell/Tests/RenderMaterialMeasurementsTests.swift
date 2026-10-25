import Assets
import CryptoKit
import Diagnostics
import Metal
import Rendering
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class RenderMaterialMeasurementsTests: XCTestCase {
    func testRepeatedWorkshopDocumentsKeepTheirExactFrames() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_RENDER_MATERIAL_OUTPUT"] else {
            throw XCTSkip("Explicit comparison of repeated workshop documents")
        }
        let fixture = try EditorFeedbackFixture(mode: .off, size: SIMD3(32, 8, 32))
        defer { fixture.remove() }
        let materials = try TestResources.materials()
        let root = fixture.session
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1024, height: 640, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let memoryBefore = try XCTUnwrap(ProcessMemory.read())
        let allocatedBefore = device.currentAllocatedSize
        let started = ProcessInfo.processInfo.systemUptime
        let cpuStarted = ScenarioBenchmark.cpuTime()
        root.open(fixture.file, preparedMaterials: materials)
        await root.waitForOpening()
        XCTAssertNotNil(root.editing, root.details)
        let firstReady = (ProcessInfo.processInfo.systemUptime - started) * 1000
        _ = try await waitForTerrain(XCTUnwrap(root.coordinator))
        let renderer = try XCTUnwrap(root.renderer)
        _ = try await draw(renderer, texture: texture)
        let expected = digest(texture)
        let firstExact = (ProcessInfo.processInfo.systemUptime - started) * 1000
        var copies: [Double] = []
        var returns: [Double] = []
        var images = [expected]
        for index in 0..<10 {
            let beginning = ProcessInfo.processInfo.systemUptime
            try await root.workshop.create(fixture.value, to: fixture.root.appendingPathComponent("copy-\(index).nbt"), newStructure: true)
            let child = try XCTUnwrap(root.workshop.activeEditor)
            _ = try await waitForTerrain(XCTUnwrap(child.coordinator))
            _ = try await draw(XCTUnwrap(child.renderer), texture: texture)
            copies.append((ProcessInfo.processInfo.systemUptime - beginning) * 1000)
            images.append(digest(texture))
            XCTAssertEqual(images.last, expected)
            let returning = ProcessInfo.processInfo.systemUptime
            root.workshop.returnToDocument()
            await root.terrainDemand.wait()
            _ = try await waitForTerrain(XCTUnwrap(root.coordinator))
            _ = try await draw(renderer, texture: texture)
            returns.append((ProcessInfo.processInfo.systemUptime - returning) * 1000)
            XCTAssertEqual(digest(texture), expected)
        }
        let memoryAfter = try XCTUnwrap(ProcessMemory.read())
        let allocatedAfter = device.currentAllocatedSize
        let copiesCPU = ScenarioBenchmark.cpuTime() - cpuStarted
        var wall: [Double] = []
        var gpu: [Double] = []
        let frameCPU = ScenarioBenchmark.cpuTime()
        for _ in 0..<240 {
            let beginning = ProcessInfo.processInfo.systemUptime
            gpu.append(try await draw(renderer, texture: texture))
            wall.append((ProcessInfo.processInfo.systemUptime - beginning) * 1000)
        }
        let frameCPUTime = ScenarioBenchmark.cpuTime() - frameCPU
        let source = try Data(contentsOf: fixture.file) + materials.fingerprint
        let report: [String: Any] = [
            "fixture_sha256": SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined(),
            "images": images, "first_ready_ms": firstReady, "first_exact_ms": firstExact,
            "copies_ms": copies, "returns_ms": returns, "open_and_copies_cpu_ms": copiesCPU,
            "frame_wall_ms": wall, "frame_gpu_ms": gpu, "frames_cpu_ms": frameCPUTime,
            "memory_before": memoryBefore.fields, "memory_after": memoryAfter.fields,
            "gpu_bytes_before": allocatedBefore, "gpu_bytes_after": allocatedAfter,
            "texture_layers": materials.textures.count, "object_atlas_bytes": materials.objects?.atlas.pixels.count ?? 0,
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue, "viewport": [1024, 640],
            "scope": "Release offscreen; ten retained copies; prepared CPU materials; no live input or display presentation",
        ]
        XCTAssertEqual(root.workshop.documents.count, 10)
        await root.shutdown()
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
    }

    private func draw(_ renderer: MetalRenderer, texture: any MTLTexture) async throws -> Double {
        let camera = CameraSnapshot(position: SIMD3(16, 18, -30), forward: SIMD3(0, -0.3, 1), aspect: 1.6, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.time = 0
        frame.effectTime = 0
        return try await withCheckedThrowingContinuation { done in
            Task {
                await renderer.draw(frame) { milliseconds, error in
                    if let error { done.resume(throwing: WorldError.invalid(error)) } else { done.resume(returning: milliseconds) }
                }
            }
        }
    }

    private func digest(_ texture: any MTLTexture) -> String {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return SHA256.hash(data: pixels).map { String(format: "%02x", $0) }.joined()
    }
}
