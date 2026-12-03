import Assets
import CryptoKit
import Diagnostics
import Document
import Foundation
import Metal
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class R512StreamingMeasurementsTests: XCTestCase {
    func testColdWarmFlightAndTeleportCompleteExactFrames() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_OPENING_WORLD"], let destination = environment["STRUCTURA_PERFORMANCE_OUTPUT"] else {
            throw XCTSkip("Set a read-only world and a report directory for the R512 streaming route")
        }
        let world = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: destination).standardizedFileURL.resolvingSymlinksInPath()
        guard !output.pathComponents.starts(with: world.pathComponents) else {
            throw WorldError.invalid("The R512 report directory must be outside the input world")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("structura-r512-streaming-" + UUID().uuidString)
        let cache = scratch.appendingPathComponent("terrain")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let resources = Clock()
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        var report: [String: Any] = [
            "world": world.path, "pid": ProcessInfo.processInfo.processIdentifier, "radius_blocks": TerrainRange.blocks, "resolution": [1280, 720],
            "scope": "Release; two fresh read-only sessions in one process; temporary terrain cache; uncontrolled OS file cache; offscreen Metal completion",
            "resources_wall_ms": resources.elapsed, "resources_cpu_ms": resources.cpuElapsed,
            "thermal_before": ProcessInfo.processInfo.thermalState.rawValue,
        ]
        do {
            let cold = try await run(world: world, materials: materials, scratch: scratch, cache: cache, travel: false)
            report["cold"] = cold
            let warm = try await run(world: world, materials: materials, scratch: scratch, cache: cache, travel: true)
            report["warm"] = warm
            let coldStages = try XCTUnwrap(cold["stages"] as? [[String: Any]])
            let warmStages = try XCTUnwrap(warm["stages"] as? [[String: Any]])
            let coldOpen = try XCTUnwrap(coldStages.first)
            let warmOpen = try XCTUnwrap(warmStages.first)
            let returned = try XCTUnwrap(warmStages.last)
            let hash = try XCTUnwrap(coldOpen["exact_pixel_sha256"] as? String)
            XCTAssertEqual(warmOpen["exact_pixel_sha256"] as? String, hash)
            XCTAssertEqual(returned["exact_pixel_sha256"] as? String, hash)
            XCTAssertEqual(coldOpen["disk_hits"] as? Int, 0)
            XCTAssertGreaterThan(try XCTUnwrap(warmOpen["disk_hits"] as? Int), 0)
        } catch {
            report["error"] = error.localizedDescription
            try write(report, to: output)
            throw error
        }
        report["thermal_after"] = ProcessInfo.processInfo.thermalState.rawValue
        try write(report, to: output)
    }

    private func run(world: URL, materials: MaterialLibrary, scratch: URL, cache: URL, travel: Bool) async throws -> [String: Any] {
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
            let start = Clock()
            let scene = try await FullRouteMeasurementDriver(world: world, materials: materials, output: scratch, cache: cache)
            do {
                let documentMilliseconds = start.elapsed
                let session = scene.session
                session.rotateCamera(to: SIMD2(0, 25))
                session.viewOptions.animatedTextures = false
                session.viewOptions.dayTime = 6000
                session.viewOptions.clouds = false
                session.viewOptions.weatherMode = .clear
                let origin = session.camera.position
                let coordinator = try XCTUnwrap(session.coordinator)
                let firstFrame = try await frame(in: scene, since: start)
                var stages = [try await settle("open", in: scene, since: start, following: [firstFrame])]
                var cancelledActive = 0
                if travel {
                    let flight = Clock()
                    session.startLooking()
                    session.input.active = true
                    session.camera.keys = [ViewportKey.a]
                    var frames: [Frame] = []
                    for _ in 0..<120 {
                        frames.append(try await frame(in: scene, since: flight, delta: 1.0 / 60))
                        try await Task.sleep(for: .milliseconds(4))
                    }
                    session.startSelecting()
                    XCTAssertGreaterThan(session.camera.position.x - origin.x, 100)
                    stages.append(try await settle("flight", in: scene, since: flight, following: frames))

                    let cancelled = origin - SIMD3(1536, 0, 0)
                    let cancelledCenter = TerrainCoordinator.center(at: cancelled)
                    session.moveCamera(to: cancelled)
                    let cancellation = Clock()
                    while cancelledActive == 0 {
                        guard cancellation.elapsed < 5_000 else { throw WorldError.invalid("The superseded teleport had no active reads") }
                        let status = await coordinator.statistics()
                        if status.center == cancelledCenter { cancelledActive = status.active }
                        if cancelledActive == 0 { try await Task.sleep(for: .milliseconds(1)) }
                    }
                    let teleport = Clock()
                    session.moveCamera(to: origin + SIMD3(1536, 0, 0))
                    stages.append(try await settle("teleport", in: scene, since: teleport))

                    let back = Clock()
                    session.moveCamera(to: origin)
                    stages.append(try await settle("return", in: scene, since: back))
                }
                let status = await scene.editing.document.status()
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(scene.hasWindow)
                let device = scene.texture.device
                let resolutionProbe = travel ? try await compareResolution(in: scene) : []
                await scene.close()
                return try JSONSerialization.data(withJSONObject: [
                    "device": device.name, "document_and_offscreen_setup_ms": documentMilliseconds, "stages": stages,
                    "superseded_teleport_active_jobs": cancelledActive, "resolution_probe": resolutionProbe,
                    "counter_sets": device.counterSets?.map(\.name) ?? [],
                ])
            } catch {
                await scene.close()
                throw error
            }
        }
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: outcome.get()) as? [String: Any])
        record["memory"] = memory.fields
        XCTAssertEqual(memory.unavailableSamples, 0)
        XCTAssertFalse(memory.samplingCancelled)
        return record
    }

    private func settle(_ name: String, in scene: FullRouteMeasurementDriver, since start: Clock, following: [Frame] = []) async throws -> [String: Any] {
        let position = scene.session.camera.position
        let center = TerrainCoordinator.center(at: position)
        let coordinator = try XCTUnwrap(scene.session.coordinator)
        var frames = following
        while start.elapsed < 90_000 {
            let status = await coordinator.statistics()
            if status.center == center, status.failed > 0 { throw WorldError.invalid(status.errors.joined(separator: "; ")) }
            let exact = status.center == center && status.requested == 3357 && status.active == 0 && status.loaded + status.missing == status.requested
            let completed = try await frame(in: scene, since: start)
            frames.append(completed)
            if exact {
                let cpuMilliseconds = start.cpuElapsed
                let memory = ProcessMemory.read()?.fields
                let confirmed = await coordinator.statistics()
                XCTAssertEqual(confirmed.center, center)
                XCTAssertGreaterThanOrEqual(status.loaded, 1024, "The route needs populated R512 terrain")
                XCTAssertTrue(status.errors.isEmpty)
                XCTAssertGreaterThan(completed.quads, 0)
                let first = try XCTUnwrap(frames.first)
                let firstTerrain = try XCTUnwrap(frames.first { $0.quads > 0 })
                let rendererData = await scene.renderer.report()
                let renderer = try XCTUnwrap(JSONSerialization.jsonObject(with: rendererData) as? [String: Any])
                XCTAssertEqual(renderer["gpu_in_flight"] as? Int, 0)
                XCTAssertEqual(renderer["pending_replacements"] as? Int, 0)
                XCTAssertEqual(renderer["presented_frames"] as? Int, 0)
                let encoder = JSONEncoder()
                return [
                    "name": name, "camera": [position.x, position.y, position.z], "center": [center.x, center.z],
                    "requested": status.requested, "loaded": status.loaded, "missing": status.missing, "failed": status.failed,
                    "process_cpu_ms": cpuMilliseconds, "memory_at_exact_frame": memory as Any? ?? NSNull(),
                    "source_reads_total": status.products.sourceReads, "decodes_total": status.products.decodes,
                    "column_mesh_builds_total": status.products.meshBuilds, "terrain_section_builds_total": status.products.meshSections,
                    "disk_hits": status.products.cache?.diskHits as Any? ?? NSNull(), "cache_misses": status.products.cache?.misses as Any? ?? NSNull(),
                    "gpu_geometry_bytes": renderer["gpu_geometry_bytes"] as Any? ?? NSNull(),
                    "first": try JSONSerialization.jsonObject(with: encoder.encode(first)),
                    "first_terrain": try JSONSerialization.jsonObject(with: encoder.encode(firstTerrain)),
                    "exact": try JSONSerialization.jsonObject(with: encoder.encode(completed)),
                    "exact_pixel_sha256": digest(scene.texture), "frames": frames.count,
                    "request_to_completion_ms": previewAuditDistribution(frames.map(\.requestMilliseconds)),
                    "frame_prepare_ms": previewAuditDistribution(frames.map(\.prepareMilliseconds)),
                    "gpu_ms": previewAuditDistribution(frames.map(\.gpuMilliseconds)),
                    "encode_cpu_ms": previewAuditDistribution(frames.map(\.encodeMilliseconds)),
                    "blend_sort_cpu_ms": previewAuditDistribution(frames.map(\.sortMilliseconds)),
                ]
            }
            try await Task.sleep(for: .milliseconds(6))
        }
        throw WorldError.invalid("The R512 demand for \(name) did not finish within 90 seconds")
    }

    private func compareResolution(in scene: FullRouteMeasurementDriver) async throws -> [[String: Any]] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: scene.texture.pixelFormat, width: 640, height: 360, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let small = try XCTUnwrap(scene.texture.device.makeTexture(descriptor: descriptor))
        var results: [[String: Any]] = []
        var previous: Frame?
        for target in [scene.texture, small, small, scene.texture] {
            let start = Clock()
            var frames: [Frame] = []
            for index in 0..<15 {
                let completed = try await frame(in: scene, since: start, target: target)
                if let previous {
                    XCTAssertEqual(completed.quads, previous.quads)
                    XCTAssertEqual(completed.drawCalls, previous.drawCalls)
                    XCTAssertEqual(completed.visibleColumns, previous.visibleColumns)
                }
                previous = completed
                if index >= 3 { frames.append(completed) }
            }
            let exact = try XCTUnwrap(frames.last)
            results.append([
                "width": target.width, "height": target.height, "samples": frames.count,
                "quads": exact.quads, "draw_calls": exact.drawCalls, "visible_columns": exact.visibleColumns,
                "gpu_ms": previewAuditDistribution(frames.map(\.gpuMilliseconds)),
                "frame_prepare_ms": previewAuditDistribution(frames.map(\.prepareMilliseconds)),
                "encode_cpu_ms": previewAuditDistribution(frames.map(\.encodeMilliseconds)),
            ])
        }
        return results
    }

    private func frame(in scene: FullRouteMeasurementDriver, since start: Clock, delta: Double? = nil, target: (any MTLTexture)? = nil) async throws -> Frame {
        let completion = try await scene.draw(action: nil, record: false, delta: delta, tickSession: target == nil, target: target)
        let samples = await scene.renderer.recordedFrames(since: completion.requestedAt)
        let sample = try XCTUnwrap(samples.last)
        return Frame(
            elapsedMilliseconds: (completion.completedAt - start.wall) * 1000,
            requestMilliseconds: (completion.completedAt - completion.requestedAt) * 1000,
            gpuMilliseconds: try XCTUnwrap(completion.gpuMilliseconds), encodeMilliseconds: try XCTUnwrap(sample.encodingCPU),
            prepareMilliseconds: sample[.prepare], sortMilliseconds: sample.transparencySortCPU ?? 0,
            quads: sample.quads, drawCalls: sample.drawCalls, visibleColumns: sample.visibleColumns)
    }

    private func digest(_ texture: any MTLTexture) -> String {
        var pixels = Data(count: texture.width * texture.height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return SHA256.hash(data: pixels).map { String(format: "%02x", $0) }.joined()
    }

    private func write(_ report: [String: Any], to output: URL) throws {
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("r512-streaming.json"), options: .atomic)
    }

    @MainActor private struct Clock: Sendable {
        let wall = ProcessInfo.processInfo.systemUptime
        let cpu = ScenarioBenchmark.cpuTime()
        var elapsed: Double { (ProcessInfo.processInfo.systemUptime - wall) * 1000 }
        var cpuElapsed: Double { ScenarioBenchmark.cpuTime() - cpu }
    }

    private struct Frame: Encodable {
        let elapsedMilliseconds: Double
        let requestMilliseconds: Double
        let gpuMilliseconds: Double
        let encodeMilliseconds: Double
        let prepareMilliseconds: Double
        let sortMilliseconds: Double
        let quads: Int
        let drawCalls: Int
        let visibleColumns: Int
    }
}
