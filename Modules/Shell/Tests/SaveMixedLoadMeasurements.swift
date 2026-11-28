import Concurrency
import CryptoKit
import Diagnostics
import Document
import Editing
import Formats
import Foundation
import Maps
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor extension SaveResponsivenessTests {
    func testMeasureReadySceneInteractions() async throws { try await measureMixedLoad(.ready) }
    func testMeasureFlightAndMapInteractions() async throws { try await measureMixedLoad(.flight) }
    func testMeasureFlightMapAndAcceptedSaveInteractions() async throws { try await measureMixedLoad(.flightWithSave) }

    private func measureMixedLoad(_ load: SceneLoad) async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        let output = URL(fileURLWithPath: try XCTUnwrap(environment["STRUCTURA_PERFORMANCE_OUTPUT"]))
        let fixture = try MixedLoadWorld()
        defer { fixture.remove() }
        let graphics = try await FullRouteMeasurementDriver(
            world: fixture.world, materials: TestResources.materials(), output: fixture.root, width: 320, height: 180,
            cache: fixture.root.appendingPathComponent("terrain-cache"))
        do {
            let report = try await measure(load, in: graphics, fixture: fixture, environment: environment)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try report.write(to: output.appendingPathComponent(load.rawValue + ".json"), options: .atomic)
        } catch {
            await graphics.close()
            throw error
        }
        await graphics.close()
    }

    private func measure(
        _ load: SceneLoad, in graphics: FullRouteMeasurementDriver, fixture: MixedLoadWorld, environment: [String: String]
    ) async throws -> Data {
        let session = graphics.session
        let editing = graphics.editing
        let coordinator = try XCTUnwrap(session.coordinator)
        session.camera.position = SIMD3(8.5, 24, 8.5)
        session.camera.yaw = 0
        session.camera.pitch = 0
        session.camera.speed = FlightCamera.worldSpeed
        session.viewOptions.animatedTextures = false
        session.viewOptions.clouds = false
        session.viewOptions.weatherMode = .clear
        session.revealSidePanels()
        try await graphics.waitForInitialTerrain()
        editing.perform { document, id in try await document.fill(fixture.editedArea, with: fixture.replacement, id: id) }
        await editing.waitForAction()
        guard editing.statusModel.isDirty else { throw WorldError.invalid(editing.statusModel.message) }
        try await graphics.waitForInitialTerrain()
        await session.maps.waitUntilIdle()
        try await graphics.draw(action: nil, record: false)
        XCTAssertFalse(graphics.hasWindow)
        let origin = session.camera.position
        if load != .ready {
            session.startLooking()
            session.input.active = true
            session.camera.keys = [ViewportKey.w]
        }

        let scheduler = WorkScheduler.shared
        let terrainBefore = await coordinator.statistics()
        let mapBefore = try JSONDecoder().decode(MapDiagnostics.self, from: await session.maps.diagnostics())
        let workBefore = scheduler.report()
        let thermalBefore = ProcessInfo.processInfo.thermalState.rawValue
        let memoryBefore = ProcessMemory.read()
        let cpuBefore = ScenarioBenchmark.cpuTime()
        scheduler.configure(.profile)
        defer { scheduler.configure(workBefore.mode, profile: DiagnosticLogging.profile) }
        let clock = ContinuousClock()
        let started = clock.now
        let beganAt = ProcessInfo.processInfo.systemUptime
        var samples: [PointSample] = []
        var pendingSave: Task<SaveSample, Error>?
        var gpuSamples = 0
        var gpuTotal = 0.0
        var runningPeak = 0
        var waitingPeak = 0
        for frame in 0..<1200 {
            try await clock.sleep(until: started.advanced(by: .milliseconds(frame * 50)))
            let drawn = try await graphics.draw(action: nil, record: false, delta: 0.05)
            if frame == 0, load != .ready, session.camera.position.z <= origin.z {
                throw WorldError.invalid("The measured flight did not start")
            }
            if let milliseconds = drawn.gpuMilliseconds {
                gpuSamples += 1
                gpuTotal += milliseconds
            }
            if frame.isMultiple(of: 12) {
                if load == .flightWithSave, samples.count == 50 {
                    pendingSave = Task {
                        let requestedAt = ProcessInfo.processInfo.systemUptime
                        try await editing.saveAccepted()
                        return SaveSample(requestedAt: requestedAt, completedAt: ProcessInfo.processInfo.systemUptime)
                    }
                    await Task.yield()
                }
                let target = BlockPosition(x: 4 + samples.count % 8, y: 15, z: Int(floor(session.camera.position.z)))
                samples.append(try await samplePoint(target, in: session.maps, pendingSave: pendingSave))
            }
            let demand = scheduler.statistics
            runningPeak = max(runningPeak, demand.running)
            waitingPeak = max(waitingPeak, demand.waiting)
        }
        try await clock.sleep(until: started.advanced(by: .seconds(60)))
        let endedAt = ProcessInfo.processInfo.systemUptime
        let cpuMilliseconds = ScenarioBenchmark.cpuTime() - cpuBefore
        let memoryAfter = ProcessMemory.read()
        let thermalAfter = ProcessInfo.processInfo.thermalState.rawValue
        let workAfter = scheduler.report()
        let terrainAfter = await coordinator.statistics()
        let mapAfter = try JSONDecoder().decode(MapDiagnostics.self, from: await session.maps.diagnostics())
        let destination = session.camera.position
        session.startSelecting()
        let saved = try await pendingSave?.value

        XCTAssertEqual(samples.count, 100)
        XCTAssertFalse(graphics.hasWindow)
        if load == .ready {
            XCTAssertEqual(destination, origin)
        } else {
            XCTAssertGreaterThan(destination.z - origin.z, 3800)
            XCTAssertGreaterThan(terrainAfter.products.meshBuilds, terrainBefore.products.meshBuilds)
            XCTAssertGreaterThan(mapAfter.surface?.published ?? 0, mapBefore.surface?.published ?? 0)
        }
        let duringSave = samples.filter { sample in
            saved.map { sample.requestedAt <= $0.completedAt && sample.completedAt >= $0.requestedAt } ?? false
        }.count
        if load == .flightWithSave {
            XCTAssertGreaterThan(duringSave, 0)
            XCTAssertEqual(editing.statusModel.saveProgress?.snapshot.outcome, .completed)
            XCTAssertFalse(editing.statusModel.isDirty)
            try fixture.verifySaved()
        } else {
            XCTAssertTrue(editing.statusModel.isDirty)
            XCTAssertEqual(try Data(contentsOf: fixture.region), fixture.originalRegion)
        }

        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        let result: [String: Any] = [
            "status": "complete", "scenario": load.rawValue, "process_id": ProcessInfo.processInfo.processIdentifier,
            "source_sha256": environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull(),
            "edited_region_sha256": SHA256.hash(data: fixture.originalRegion).map { String(format: "%02x", $0) }.joined(),
            "duration_seconds": endedAt - beganAt, "process_cpu_ms": cpuMilliseconds, "thermal_before": thermalBefore, "thermal_after": thermalAfter,
            "memory_before": memoryBefore?.fields as Any? ?? NSNull(), "memory_after": memoryAfter?.fields as Any? ?? NSNull(),
            "point_samples": try object(samples), "overlapping_save_requests": duringSave,
            "save": try saved.map { try object($0) } ?? NSNull(), "saved_columns": saved == nil ? 0 : fixture.editedArea.columnCount,
            "camera_distance_z": destination.z - origin.z, "drawn_frames": 1200, "gpu_samples": gpuSamples, "gpu_total_ms": gpuTotal,
            "terrain_mesh_builds": terrainAfter.products.meshBuilds - terrainBefore.products.meshBuilds,
            "surface_publications": (mapAfter.surface?.published ?? 0) - (mapBefore.surface?.published ?? 0),
            "scheduler_before": try object(workBefore), "scheduler_after": try object(workAfter),
            "scheduler_running_sampled_peak": runningPeak, "scheduler_waiting_sampled_peak": waitingPeak,
        ]
        return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    }

    private func samplePoint(_ target: BlockPosition, in maps: MapSession, pendingSave: Task<SaveSample, Error>?) async throws -> PointSample {
        let start = ProcessInfo.processInfo.systemUptime
        var attempts = 1
        var hit = try await resolve(target, in: maps)
        if hit == nil, let pendingSave {
            let save = try await pendingSave.value
            if save.completedAt >= start {
                attempts += 1
                hit = try await resolve(target, in: maps)
            }
        }
        let result = try XCTUnwrap(try hit?.get(), "Map point was not delivered at \(target)")
        guard result == target else { throw WorldError.invalid("Map point \(result) differs from \(target)") }
        return PointSample(requestedAt: start, completedAt: ProcessInfo.processInfo.systemUptime, attempts: attempts, point: result)
    }

    private func resolve(_ target: BlockPosition, in maps: MapSession) async throws -> Result<BlockPosition?, Error>? {
        var result: Result<BlockPosition?, Error>?
        guard maps.resolvePoint(target, projection: .top, completion: { result = $0 }) else {
            throw WorldError.invalid("Unable to start the exact map request")
        }
        await maps.waitForPicking()
        return result
    }
}

private enum SceneLoad: String {
    case ready = "ready-scene"
    case flight = "flight-and-map"
    case flightWithSave = "flight-map-and-save"
}

private struct PointSample: Encodable {
    let requestedAt: Double
    let completedAt: Double
    let attempts: Int
    let point: BlockPosition
}

private struct SaveSample: Encodable, Sendable {
    let requestedAt: Double
    let completedAt: Double
}

private struct MixedLoadWorld: Sendable {
    let root: URL
    var world: URL { root.appendingPathComponent("world") }
    var region: URL { world.appendingPathComponent("region/r.0.0.mca") }
    let editedArea = BlockSelection(.zero, .init(x: 63, y: 0, z: 255))
    let replacement = BlockState(name: "minecraft:gold_block", properties: [:])
    let originalRegion: Data

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-mixed-load-" + UUID().uuidString)
        let world = root.appendingPathComponent("world")
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: root) } }
        let regionFolder = world.appendingPathComponent("region")
        try FileManager.default.createDirectory(at: regionFolder, withIntermediateDirectories: true)
        let section: NBT = .compound([
            "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
            "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
        ])
        var columns: [ColumnAddress: Data] = [:]
        for z in -4...272 {
            for x in (z < 16 ? -2...3 : -1...1) {
                columns[.init(x: x, z: z)] = try NBTWriter.encode(
                    .compound([
                        "DataVersion": .int(3955), "xPos": .int(Int32(x)), "zPos": .int(Int32(z)), "Status": .string("minecraft:full"),
                        "sections": .list(type: 10, [section]), "block_entities": .list(type: 10, []),
                    ]))
            }
        }
        try AnvilWriter.write(columns, to: regionFolder)
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(24), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        originalRegion = try Data(contentsOf: regionFolder.appendingPathComponent("r.0.0.mca"))
        self.root = root
        finished = true
    }

    func verifySaved() throws {
        let reader = AnvilReader(world: world)
        for address in editedArea.columns {
            let page = try XCTUnwrap(reader.read(address)?.sections[0])
            XCTAssertEqual(page.state(0, 0, 0), replacement)
            XCTAssertEqual(page.state(15, 0, 15), replacement)
            XCTAssertEqual(page.state(0, 15, 0).name, "minecraft:stone")
        }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
