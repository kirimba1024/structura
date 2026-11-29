import Concurrency
import CryptoKit
import Diagnostics
import Formats
import Foundation
import Maps
import Meshing
import Metal
import PixelUI
import Rendering
import TestSupport
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class IdleSceneMeasurementsTests: XCTestCase {
    private static let seconds = 60
    private static let width = 320
    private static let height = 180

    func testMeasureReadySceneWithoutAnimation() async throws { try await measure(animated: false) }
    func testMeasureReadySceneWithAnimation() async throws { try await measure(animated: true) }

    private func measure(animated: Bool) async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"])
        let world = try makeTestWorld(block: "minecraft:water")
        defer { try? FileManager.default.removeItem(at: world) }
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: region)
        let level = world.appendingPathComponent("level.dat")
        let metadata: NBT = .compound([
            "Data": .compound([
                "DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(26), "SpawnZ": .int(6),
            ])
        ])
        let metadataBytes = try Deflater.encode(NBTWriter.encode(metadata), gzip: true)
        try metadataBytes.write(to: level)
        let logDirectory = world.appendingPathComponent("logs")
        let issues = IssueLog(directory: logDirectory, mode: .normal)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", logDirectory.path]), issues: issues)
        let scheduler = WorkScheduler.shared
        let previous = scheduler.report().mode
        scheduler.configure(.normal, profile: DiagnosticLogging.profile)
        defer { scheduler.configure(previous, profile: DiagnosticLogging.profile) }
        let result: [String: Any]
        do {
            let materials = try TestResources.materials()
            let water = try XCTUnwrap(materials.layers["water_still"])
            XCTAssertTrue(materials.animations.contains { $0.base == water && $0.frames.count > 1 })
            session.open(world, preparedMaterials: materials)
            await session.waitForOpening()
            if let failure = session.openingFailure { throw WorldError.invalid(failure.message + " " + failure.details) }
            result = try await measureReadyScene(session, animated: animated)
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: region), original)
        XCTAssertEqual(try Data(contentsOf: level), metadataBytes)
        let fields = result.merging([
            "process_id": ProcessInfo.processInfo.processIdentifier, "fixture_sha256": digest(original + metadataBytes),
        ]) { _, new in new }
        let output = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        try data.write(to: output.appendingPathComponent(animated ? "animated.json" : "static.json"), options: .atomic)
    }

    private func measureReadyScene(_ session: DocumentSession, animated: Bool) async throws -> [String: Any] {
        let coordinator = try XCTUnwrap(session.coordinator)
        let renderer = try XCTUnwrap(session.renderer)
        let editing = try XCTUnwrap(session.editing)
        session.startSelecting()
        session.viewOptions.animatedTextures = false
        session.viewOptions.clouds = false
        session.viewOptions.weatherMode = .clear
        session.viewOptions.effectPreviews = false
        session.viewOptions.useWorldTime = false
        session.camera.position = SIMD3(8.5, 26, 6.5)
        let position = session.camera.position
        await session.terrainDemand.wait()
        await coordinator.update(position: position)
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while true {
            let terrain = await coordinator.statistics()
            guard terrain.errors.isEmpty else { throw WorldError.invalid(terrain.errors.joined(separator: "\n")) }
            if terrain.active == 0, terrain.loaded + terrain.missing == terrain.requested {
                XCTAssertEqual(terrain.loaded, 1)
                break
            }
            guard ContinuousClock.now < deadline else { throw WorldError.invalid("The idle scene did not settle") }
            try await Task.sleep(for: .milliseconds(20))
        }
        session.maps.radius = 1
        session.revealSidePanels()
        session.updateMap(force: true)
        await session.maps.waitUntilIdle()
        let map = try XCTUnwrap(session.maps.surfaceFrame)
        let block = BlockPosition(x: 8, y: 15, z: 8)
        let cell = map.coordinates(block)
        guard map.exactPosition(x: cell.x, z: cell.y) == block else { throw WorldError.invalid("The ready map does not contain the water column") }
        await session.issues.journal?.waitUntilIdle()

        let viewport = MetalViewport(session: session)
        viewport.setFrameSize(CGSize(width: Self.width, height: Self.height))
        let texture = try SceneCapture.texture(in: session, width: Self.width, height: Self.height)
        let camera = CameraSnapshot(
            position: position, forward: simd_normalize(SIMD3<Float>(0, -4, 1)),
            aspect: Float(Self.width) / Float(Self.height), inputAt: nil)
        func draw() async throws -> Double {
            var frame = viewport.sceneFrame(texture: texture, camera: camera)
            frame.time = 0
            frame.presentationActivity = viewport.frameActivity.rawValue
            let request = frame
            let (gpu, error) = await withCheckedContinuation { (done: CheckedContinuation<(Double, String?), Never>) in
                Task { await renderer.draw(request) { gpu, error in done.resume(returning: (gpu, error)) } }
            }
            if let error { throw WorldError.invalid(error) }
            return gpu
        }
        for _ in 0..<4 { _ = try await draw() }
        let reference = SceneCapture.pixels(texture)
        session.viewOptions.animatedTextures = animated
        let activity = viewport.frameActivity
        guard activity == (animated ? .animation : .onDemand) else { throw WorldError.invalid("The requested idle frame policy is unavailable") }
        let fps = activity == .animation ? Int(activity.framesPerSecond(visible: true, maximum: 60)) : 0

        var animatedPixels: String?
        if animated {
            for _ in 0..<6 {
                try await Task.sleep(for: .milliseconds(55))
                _ = try await draw()
                let pixels = SceneCapture.pixels(texture)
                if pixels != reference {
                    animatedPixels = digest(Data(pixels))
                    break
                }
            }
            guard animatedPixels != nil else { throw WorldError.invalid("Water animation did not change the offscreen pixels") }
        }

        let before = await coordinator.statistics()
        let mapBefore = try JSONDecoder().decode(MapDiagnostics.self, from: await session.maps.diagnostics())
        let scheduler = WorkScheduler.shared
        let queueBefore = scheduler.report()
        XCTAssertEqual(queueBefore.running + queueBefore.waiting, 0)
        let revision = editing.documentRevision
        let thermalBefore = ProcessInfo.processInfo.thermalState.rawValue
        let memoryBefore = try XCTUnwrap(ProcessMemory.read())
        let clock = ContinuousClock()
        let start = clock.now
        let beganAt = ProcessInfo.processInfo.systemUptime
        let startCPU = ScenarioBenchmark.cpuTime()
        var gpuSamples = 0
        var totalGPU = 0.0
        for index in 0..<(Self.seconds * fps) {
            let interval = 1.0 / Double(fps)
            try await clock.sleep(until: start.advanced(by: .seconds(Double(index) * interval)))
            session.tick(at: ProcessInfo.processInfo.systemUptime, delta: interval, fast: false)
            let gpu = try await draw()
            XCTAssertGreaterThan(gpu, 0)
            gpuSamples += 1
            totalGPU += gpu
        }
        try await clock.sleep(until: start.advanced(by: .seconds(Self.seconds)))
        let duration = ProcessInfo.processInfo.systemUptime - beganAt
        let cpu = ScenarioBenchmark.cpuTime() - startCPU
        let memoryAfter = try XCTUnwrap(ProcessMemory.read())
        let thermalAfter = ProcessInfo.processInfo.thermalState.rawValue
        let queueAfter = scheduler.report()
        let measuredFrames = await renderer.recordedFrames(since: beganAt)
        let after = await coordinator.statistics()
        let mapAfter = try JSONDecoder().decode(MapDiagnostics.self, from: await session.maps.diagnostics())
        let acceptedBefore = Dictionary(uniqueKeysWithValues: queueBefore.categories.map { ($0.name, $0.accepted) })
        let accepted = Dictionary(
            uniqueKeysWithValues: queueAfter.categories.compactMap { job -> (String, Int)? in
                let delta = job.accepted - acceptedBefore[job.name, default: 0]
                return delta > 0 ? (job.name, delta) : nil
            })
        let work = [
            "terrain_reads": after.products.sourceReads - before.products.sourceReads,
            "terrain_source_bytes": after.products.sourceBytes - before.products.sourceBytes,
            "terrain_decodes": after.products.decodes - before.products.decodes,
            "terrain_meshes": after.products.meshBuilds - before.products.meshBuilds,
            "graphics_preparations": accepted["Graphics setup", default: 0],
            "map_preparations": accepted["Map preparation", default: 0],
            "map_texture_changes": accepted["Map texture changes", default: 0],
            "map_volume_decodes": mapAfter.volumeDecodes - mapBefore.volumeDecodes,
            "map_surface_publications": (mapAfter.surface?.published ?? 0) - (mapBefore.surface?.published ?? 0),
        ]
        XCTAssertTrue(work.values.allSatisfy { $0 == 0 }, String(describing: work))
        XCTAssertEqual(after.loaded, before.loaded)
        XCTAssertEqual(after.active, 0)
        XCTAssertEqual(queueAfter.running + queueAfter.waiting, 0)
        XCTAssertTrue(session.editing === editing)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(session.camera.position, position)
        XCTAssertEqual(viewport.frameActivity, activity)
        XCTAssertEqual(measuredFrames.isEmpty, !animated)
        XCTAssertEqual(gpuSamples, animated ? Self.seconds * 30 : 0)
        XCTAssertEqual(session.maps.surfaceFrame?.renderID, map.renderID)
        XCTAssertNil(viewport.window)

        session.viewOptions.animatedTextures = false
        let resumedAt = ProcessInfo.processInfo.systemUptime
        _ = try await draw()
        let nextFrame = (ProcessInfo.processInfo.systemUptime - resumedAt) * 1000
        XCTAssertEqual(SceneCapture.pixels(texture), reference)
        return [
            "activity": activity.rawValue, "duration_seconds": duration, "animated_textures": animated,
            "offscreen_size": [Self.width, Self.height], "terrain_columns": after.loaded, "scheduled_fps": fps,
            "process_cpu_ms": cpu, "process_cpu_ms_per_second": cpu / duration,
            "gpu_submissions_completed": gpuSamples, "gpu_total_ms": totalGPU, "gpu_ms_per_second": totalGPU / duration,
            "renderer_retained_frame_samples": measuredFrames.count,
            "queue_before": ["running": queueBefore.running, "waiting": queueBefore.waiting],
            "queue_after": ["running": queueAfter.running, "waiting": queueAfter.waiting], "accepted_jobs": accepted,
            "thermal_before": thermalBefore, "thermal_after": thermalAfter,
            "memory_before": memoryBefore.fields, "memory_after": memoryAfter.fields,
            "footprint_delta_bytes": Int64(memoryAfter.footprintBytes) - Int64(memoryBefore.footprintBytes), "work": work,
            "next_offscreen_frame_ms": nextFrame, "still_pixels_sha256": digest(Data(reference)),
            "animated_pixels_sha256": animatedPixels as Any? ?? NSNull(),
        ]
    }

    private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
