import Analysis
import Assets
import Concurrency
import CryptoKit
import Foundation
import Maps
import Meshing
import Metal
import QuartzCore
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorldOpeningMeasurementsTests: XCTestCase {
    func testReadOnlyWorldOpeningAndOffscreenFrames() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_OPENING_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_OPENING_WORLD to measure an existing world without writing it")
        }
        let output = URL(fileURLWithPath: environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-world-opening")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("structura-opening-measurement-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1680, height: 1424, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let resourcesStarted = CACurrentMediaTime()
        let materials = try await WorkPool(name: "Opening measurement resources", count: 1).run { try TestResources.materials() }
        let resourcesMilliseconds = (CACurrentMediaTime() - resourcesStarted) * 1000
        let cachePath = environment["STRUCTURA_OPENING_CACHE"]
        let options = try LaunchOptions((cachePath.map { ["--cache", $0] } ?? ["--no-cache"]) + ["--logs", temporary.path])
        let preferences = WorkspacePreferences()
        preferences.view.animatedTextures = false
        let session = DocumentSession(options: options, preferences: preferences)
        let started = CACurrentMediaTime()
        let cpuStarted = ScenarioBenchmark.cpuTime()
        session.open(URL(fileURLWithPath: path), preparedMaterials: materials)
        await session.waitForOpening()
        let documentMilliseconds = (CACurrentMediaTime() - started) * 1000
        let renderer = try XCTUnwrap(session.renderer, session.details)
        let coordinator = try XCTUnwrap(session.coordinator)
        var heartbeat: [Double] = []
        let pulse = Task { @MainActor in
            var previous = CACurrentMediaTime()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(4))
                let now = CACurrentMediaTime()
                heartbeat.append((now - previous) * 1000)
                previous = now
            }
        }
        var frames = 0
        var firstTerrainMilliseconds: Double?
        var status = await coordinator.statistics()
        do {
            while status.active > 0 {
                guard CACurrentMediaTime() - started < 120 else { throw WorldError.invalid("World opening timed out") }
                try await draw(renderer, texture: texture, session: session)
                frames += 1
                if frames % 8 == 0 {
                    status = await coordinator.statistics()
                    if status.loaded > 0, firstTerrainMilliseconds == nil { firstTerrainMilliseconds = (CACurrentMediaTime() - started) * 1000 }
                }
                try await Task.sleep(for: .milliseconds(4))
            }
            let terrainMilliseconds = (CACurrentMediaTime() - started) * 1000
            await session.maps.waitUntilIdle()
            let mapsMilliseconds = (CACurrentMediaTime() - started) * 1000
            pulse.cancel()
            await pulse.value
            var steady: [Double] = []
            for _ in 0..<64 {
                let before = CACurrentMediaTime()
                try await draw(renderer, texture: texture, session: session)
                steady.append((CACurrentMediaTime() - before) * 1000)
            }
            let graphicsData = await renderer.report()
            let mapsData = try await session.maps.diagnostics()
            let graphics = try JSONSerialization.jsonObject(with: graphicsData)
            let maps = try JSONSerialization.jsonObject(with: mapsData)
            var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            let pixelDigest = SHA256.hash(data: Data(pixels)).map { String(format: "%02x", $0) }.joined()
            let sparsePreview = try await measureSparsePreview(renderer, texture: texture, session: session)
            let products = try JSONSerialization.jsonObject(with: JSONEncoder().encode(status.products))
            let report: [String: Any] = [
                "scope":
                    "Existing world read-only; R512, fresh Store; resources measured separately; 1680x1424 offscreen Metal completion, no window or present; OS cache uncontrolled",
                "terrain_cache": cachePath == nil ? "off" : "explicit measurement directory", "products": products,
                "resources_ms": resourcesMilliseconds, "document_ms": documentMilliseconds, "terrain_ms": terrainMilliseconds,
                "maps_ms": mapsMilliseconds, "cpu_ms": ScenarioBenchmark.cpuTime() - cpuStarted,
                "first_terrain_observed_ms": firstTerrainMilliseconds ?? 0, "loaded": status.loaded, "requested": status.requested,
                "missing": status.missing, "reads": status.readCount, "mesh_ms": status.meshMilliseconds, "cpu_bytes": status.cpuBytes,
                "opening_frames": frames, "heartbeat_p99_ms": percentile(heartbeat, 0.99), "heartbeat_max_ms": heartbeat.max() ?? 0,
                "steady_completion_p50_ms": percentile(steady, 0.5), "steady_completion_p95_ms": percentile(steady, 0.95),
                "pixel_sha256": pixelDigest, "graphics": graphics, "maps": maps, "sparse_preview": sparsePreview,
                "metal_diagnostics": MetalRuntimeDiagnostics.environment,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
                to: output.appendingPathComponent("world-opening.json"))
            if let frame = session.maps.frame {
                try ExportImages.png([UInt8](frame.pixels), width: frame.imageWidth, height: frame.imageHeight).write(
                    to: output.appendingPathComponent("surface.png"))
            }
            XCTAssertEqual(status.loaded + status.missing, status.requested)
            XCTAssertTrue(status.errors.isEmpty, status.errors.joined(separator: "\n"))
            let documentStatus = await session.editing?.document.status()
            XCTAssertFalse(documentStatus?.isDirty ?? true)
        } catch {
            pulse.cancel()
            await pulse.value
            await session.shutdown()
            throw error
        }
        await session.shutdown()
    }

    private func draw(_ renderer: MetalRenderer, texture: any MTLTexture, session: DocumentSession) async throws {
        let camera = CameraSnapshot(
            position: session.camera.position, forward: session.camera.forward, aspect: Float(texture.width) / Float(texture.height), inputAt: nil)
        let frame = DrawableFrame(texture: texture, camera: camera, selection: nil, view: session.viewOptions)
        try await draw(renderer, frame: frame)
    }

    private func measureSparsePreview(_ renderer: MetalRenderer, texture: any MTLTexture, session: DocumentSession) async throws -> [String: Any] {
        let document = try XCTUnwrap(session.editing).document
        let ray = BlockRay(origin: session.camera.position, direction: SIMD3<Double>(session.camera.forward))
        let hit = try await ray.pick { try await document.buildingColumn($0) }
        let point = try XCTUnwrap(hit)
        let geometry = PreviewGeometry(vertices: [], origin: point, changedCells: 1, replacedBlocks: [point])
        let preview = try await renderer.preparePreview(geometry)
        let camera = CameraSnapshot(
            position: session.camera.position, forward: session.camera.forward, aspect: Float(texture.width) / Float(texture.height), inputAt: nil)
        var report: [String: Any] = [:]
        var expected: Data?
        for reference in [true, false] {
            var frame = DrawableFrame(texture: texture, camera: camera, preview: preview, view: session.viewOptions)
            frame.referenceTerrain = reference
            frame.presentationState = "SparsePreview"
            for _ in 0..<64 { try await draw(renderer, frame: frame) }
            let profiles = await renderer.liveMetrics()
            let profile = try XCTUnwrap(
                profiles.first { $0.context.presentation == "SparsePreview" && $0.context.terrainPath == (reference ? "reference" : "optimized") })
            var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            let digest = Data(SHA256.hash(data: Data(pixels)))
            if let expected { XCTAssertEqual(digest, expected) } else { expected = digest }
            report[reference ? "reference" : "optimized"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile))
        }
        report["identical_pixels"] = true
        return report
    }

    private func draw(_ renderer: MetalRenderer, frame: DrawableFrame) async throws {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
    }

    private func percentile(_ values: [Double], _ fraction: Double) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * fraction))]
    }
}
