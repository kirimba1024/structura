import Assets
import Diagnostics
import Document
import Formats
import Meshing
import Metal
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Editing
@testable import Rendering
@testable import Shell

@MainActor final class PreviewWorkingSetMeasurementsTests: XCTestCase {
    func testSmallWorldCancelCyclesReleasePreviewBuffersAndSessionOwners() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(80), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let originals = try ["level.dat", "region/r.0.0.mca"].map { try Data(contentsOf: world.appendingPathComponent($0)) }
        try await measure(world: world, large: false)
        for (index, path) in ["level.dat", "region/r.0.0.mca"].enumerated() {
            XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent(path)), originals[index])
        }
    }

    func testR512PreviewCancelCyclesMeasureTheLoadedWorkingSet() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_OPENING_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_OPENING_WORLD to measure read-only R512 preview cycles")
        }
        try await measure(world: URL(fileURLWithPath: path), large: true)
    }

    private func measure(world: URL, large: Bool) async throws {
        let environment = ProcessInfo.processInfo.environment
        let supplied = environment["STRUCTURA_PERFORMANCE_OUTPUT"]
        let output = URL(fileURLWithPath: supplied ?? NSTemporaryDirectory()).appendingPathComponent("preview-working-set-" + UUID().uuidString)
        guard
            !output.standardizedFileURL.resolvingSymlinksInPath().pathComponents.starts(
                with: world.standardizedFileURL.resolvingSymlinksInPath().pathComponents)
        else { throw WorldError.invalid("Preview measurements must stay outside their source world") }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: output) }
        let references = PreviewWorkingSetReferences()
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
            let materials = try await Task.detached { try TestResources.java1211Materials() }.value
            return try await self.exercise(world: world, large: large, materials: materials, output: output, references: references)
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while references.hasOwners, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        let covered = memory.attemptedSamples >= 2 && memory.unavailableSamples == 0 && !memory.samplingCancelled && memory.maximumGapMilliseconds <= 100
        let residentBudget = UInt64(large ? 2 : 4) << 30
        let footprintBudget = UInt64(large ? 3 : 4) << 30
        let withinBudget =
            memory.maximumResidentBytes.map { $0 <= residentBudget } == true && memory.maximumFootprintBytes.map { $0 <= footprintBudget } == true
        var report: [String: Any]
        switch outcome {
        case .success(let data): report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        case .failure(let error): report = ["reason": error.localizedDescription]
        }
        report["status"] = covered && withinBudget && !references.hasOwners && !references.hasResources && (try? outcome.get()) != nil ? "complete" : "failed"
        report["scope"] =
            large
            ? "Read-only R512 terrain with completed Preview/Move/Rotate-or-Mirror/Cancel cycles"
            : "Synthetic one-column world using the same preview-cycle lifecycle"
        report["pid"] = ProcessInfo.processInfo.processIdentifier
        report["world"] = world.path
        report["source_sha256"] = environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull()
        report["memory"] = memory.fields
        report["memory_after_owner_release"] = ProcessMemory.read()?.fields as Any? ?? NSNull()
        report["owners_released"] = !references.hasOwners
        report["live_preview_handles"] = references.liveHandles
        report["live_observed_preview_buffers"] = references.liveBuffers
        report["last_terrain_observation"] = references.lastTerrainObservation as Any? ?? NSNull()
        report["bounds"] = ["resident_bytes": residentBudget, "footprint_bytes": footprintBudget, "maximum_sample_gap_ms": 100]
        report["energy_scope"] = "Kernel-accounted process CPU energy in joules from RUSAGE_INFO_V6, including fixture and observation work within each cycle."
        report["gpu_scope"] = "Completed Metal frame durations and device allocation samples at preview stage boundaries."
        report["limits"] = [
            "Sampled process memory is a lower bound on the peak; allocator retention is not a live-resource count.",
            "One warmup and three measured rounds; descriptive samples, no causal speed or unbounded-retention claim.",
            "Weak buffer observations cover opaque/overlay/BLEND vertices and masks, not internal animation/order buffers.",
            "No artificial memory pressure, visible window, input-to-present, GPU energy or whole-system energy measurement.",
            "No Apply, Save or source-world write is submitted.",
        ]
        if let supplied {
            let name = large ? "r512-preview-working-set.json" : "small-preview-working-set.json"
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try await Task.detached { try data.write(to: URL(fileURLWithPath: supplied).appendingPathComponent(name), options: .atomic) }.value
        }
        _ = try outcome.get()
        XCTAssertTrue(covered)
        XCTAssertTrue(withinBudget)
        XCTAssertFalse(references.hasOwners)
        XCTAssertFalse(references.hasResources)
    }

    private func exercise(world: URL, large: Bool, materials: MaterialLibrary, output: URL, references: PreviewWorkingSetReferences) async throws -> Data {
        let driver = try await FullRouteMeasurementDriver(
            world: world, materials: materials, output: output, width: large ? 1280 : 160, height: large ? 720 : 120)
        references.session = driver.session
        references.editing = driver.editing
        references.renderer = driver.renderer
        do {
            try await driver.waitForInitialTerrain()
            let coordinator = try XCTUnwrap(driver.session.coordinator)
            let initialTerrain = await coordinator.statistics()
            guard initialTerrain.loaded >= (large ? 1024 : 1), !driver.hasWindow else {
                throw WorldError.invalid("Preview measurement has no complete headless working set")
            }
            _ = try await driver.draw(action: "Initial terrain")
            guard try await driver.exactReady(revision: driver.editing.documentRevision) else {
                throw WorldError.invalid("Initial terrain revision is not ready")
            }
            driver.session.openMap(.north)
            await driver.session.maps.waitUntilIdle()
            guard driver.session.maps.frame != nil else { throw WorldError.invalid("The native map did not become ready") }
            let map = try await driver.draw(action: "Native map")
            guard map.view == "map" else { throw WorldError.invalid("The native map was not submitted") }
            driver.session.showScene(preservingPreview: true)
            try await driver.waitForInitialTerrain()
            _ = try await driver.draw(action: "Return to scene")
            let terrain = await coordinator.statistics()
            let device = try XCTUnwrap(driver.session.device)
            let editing = driver.editing
            let initial = await editing.document.status()
            let camera = driver.session.camera.position
            let detailed = large ? SIMD3(32, 16, 32) : SIMD3(8, 8, 8)
            let cases = [
                ("dense", detailed),
                ("mixed", detailed),
                ("transparent", detailed),
                ("sparse", large ? SIMD3(128, 128, 128) : detailed),
            ]
            let origin = BlockPosition(
                x: Int(floor(camera.x / 16)) * 16 + (large ? 0 : 4),
                y: max(editing.height.minimum, min(editing.height.maximum - 128, Int(camera.y) - 16)),
                z: Int(floor(camera.z / 16)) * 16 + (large ? 0 : 4))
            var rows: [[String: Any]] = []
            for round in -1..<3 {
                for (kind, size) in cases {
                    let started = ProcessInfo.processInfo.systemUptime
                    let beforeCPU = ScenarioBenchmark.cpuTime()
                    let beforeEnergy = previewAuditCPUEnergy()
                    let beforeDeviceBytes = device.currentAllocatedSize
                    let value = try await Task.detached { try previewAuditValue(size: size, kind: kind) }.value
                    let boundsOnly = large && kind == "sparse"
                    let movement = boundsOnly ? 16 : 1
                    editing.retainClipboard(value)
                    try editing.preparePlacement(stamping: false, followCursor: false, origin: origin)
                    try await ready(editing, stage: "\(kind) round \(round) Preview", boundsOnly: boundsOnly)
                    let preview = try await driver.draw(action: kind + " Preview")
                    let previewDeviceBytes = device.currentAllocatedSize
                    references.observe(editing, renderer: driver.renderer)
                    guard editing.movePreview(to: origin + SIMD3(movement, 0, 0)) else {
                        throw WorldError.invalid("Preview refused movement at \(kind) round \(round): \(editing.statusModel.message)")
                    }
                    try await ready(editing, stage: "\(kind) round \(round) Move", boundsOnly: boundsOnly)
                    let moved = try await driver.draw(action: kind + " Move")
                    let moveDeviceBytes = device.currentAllocatedSize
                    references.observe(editing, renderer: driver.renderer)
                    editing.transformAxis = .y
                    editing.mirrorAxis = .x
                    editing.transform(mirror: round.isMultiple(of: 2))
                    try await ready(editing, stage: "\(kind) round \(round) Transform", boundsOnly: boundsOnly)
                    let transformed = try await driver.draw(action: kind + " Transform")
                    let transformDeviceBytes = device.currentAllocatedSize
                    references.observe(editing, renderer: driver.renderer)
                    editing.cancel()
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                    await editing.placementBodyWork.wait()
                    let cancelled = try await driver.draw(action: kind + " Cancel")
                    let released = ContinuousClock.now.advanced(by: .seconds(3))
                    while references.hasResources, ContinuousClock.now < released { try await Task.sleep(for: .milliseconds(5)) }
                    let state = await editing.document.status()
                    guard editing.preview == nil, editing.presentedPreview == nil, editing.placementBody == nil, !references.hasResources,
                        state.revision == initial.revision, state.isDirty == initial.isDirty, state.canUndo == initial.canUndo, state.canRedo == initial.canRedo
                    else { throw WorldError.invalid("Cancel retained preview resources or changed the source history") }
                    let current = await coordinator.statistics()
                    references.lastTerrainObservation = [
                        "round": round, "kind": kind, "loaded_before": terrain.loaded, "loaded_after": current.loaded,
                        "mesh_builds_before": terrain.products.meshBuilds, "mesh_builds_after": current.products.meshBuilds,
                        "source_cache_bytes_before": terrain.cpuBytes, "source_cache_bytes_after": current.cpuBytes,
                        "camera_before": [camera.x, camera.y, camera.z],
                        "camera_after": [driver.session.camera.position.x, driver.session.camera.position.y, driver.session.camera.position.z],
                    ]
                    guard current.loaded == terrain.loaded, current.products.meshBuilds == terrain.products.meshBuilds,
                        driver.session.camera.position == camera
                    else {
                        throw WorldError.invalid(
                            "Preview cycles changed terrain meshes, ready columns or the camera: \(String(describing: references.lastTerrainObservation))")
                    }
                    rows.append([
                        "round": round, "warmup": round < 0, "kind": kind, "extent": [size.x, size.y, size.z], "cells": value.indices.count,
                        "preview_mode": boundsOnly ? "bounds" : "geometry",
                        "movement_blocks": movement,
                        "wall_ms": (ProcessInfo.processInfo.systemUptime - started) * 1000, "process_cpu_ms": ScenarioBenchmark.cpuTime() - beforeCPU,
                        "process_cpu_energy_joules": previewAuditEnergyDifference(beforeEnergy) as Any? ?? NSNull(),
                        "preview_gpu_ms": preview.gpuMilliseconds as Any? ?? NSNull(), "move_gpu_ms": moved.gpuMilliseconds as Any? ?? NSNull(),
                        "transform_gpu_ms": transformed.gpuMilliseconds as Any? ?? NSNull(), "cancel_gpu_ms": cancelled.gpuMilliseconds as Any? ?? NSNull(),
                        "loaded_columns": current.loaded, "source_cache_bytes": current.cpuBytes,
                        "terrain_mesh_builds": current.products.meshBuilds,
                        "terrain_mesh_builds_since_start": current.products.meshBuilds - terrain.products.meshBuilds,
                        "source_reads_since_start": current.readCount - terrain.readCount,
                        "device_allocated_bytes_before_preview": beforeDeviceBytes,
                        "device_allocated_bytes_with_preview": previewDeviceBytes,
                        "device_allocated_bytes_after_move": moveDeviceBytes, "device_allocated_bytes_after_transform": transformDeviceBytes,
                        "device_allocated_bytes_after_cancel": device.currentAllocatedSize,
                        "live_preview_handles_after_cancel": references.liveHandles, "live_observed_preview_buffers_after_cancel": references.liveBuffers,
                        "memory_after_cancel": ProcessMemory.read()?.fields as Any? ?? NSNull(),
                    ])
                }
            }
            await driver.close()
            return try JSONSerialization.data(withJSONObject: [
                "loaded_columns": terrain.loaded, "source_cache_bytes": terrain.cpuBytes, "terrain_mesh_builds": terrain.products.meshBuilds,
                "frames": driver.frames.count, "cases": rows,
                "native_map_gpu_ms": map.gpuMilliseconds as Any? ?? NSNull(),
                "native_map": try JSONSerialization.jsonObject(with: JSONEncoder().encode(await driver.mapReport())),
            ])
        } catch {
            await driver.close()
            throw error
        }
    }

    private func ready(_ editing: EditingSession, stage: String, boundsOnly: Bool) async throws {
        await editing.waitForAction()
        await editing.placementBodyWork.wait()
        await editing.previewWork.wait()
        await editing.placementBodyWork.wait()
        let correctRender =
            boundsOnly
            ? editing.presentedPreview?.render == nil && editing.previewDetail.contains("Large preview: bounds only above 131,072 cells")
            : editing.presentedPreview?.render != nil
        guard editing.statusModel.actionError == nil, editing.previewFailure == nil, editing.presentedPreview?.edit != nil,
            correctRender
        else {
            throw WorldError.invalid(
                "Preview not ready at \(stage): \(editing.statusModel.message); \(editing.previewDetail); \(editing.previewFailure ?? ""); edit=\(editing.presentedPreview?.edit != nil), render=\(editing.presentedPreview?.render != nil)"
            )
        }
    }
}

@MainActor private final class PreviewWorkingSetReferences {
    weak var session: DocumentSession?
    weak var editing: EditingSession?
    weak var renderer: MetalRenderer?
    var lastTerrainObservation: [String: Any]?
    private var handles: [ObjectIdentifier: PreviewWorkingSetHandle] = [:]
    private var buffers: [ObjectIdentifier: PreviewWorkingSetBuffer] = [:]
    var hasOwners: Bool { session != nil || editing != nil || renderer != nil }
    var liveHandles: Int { handles.values.filter { $0.value != nil }.count }
    var liveBuffers: Int { buffers.values.filter { $0.value != nil }.count }
    var hasResources: Bool { liveHandles != 0 || liveBuffers != 0 }

    func observe(_ editing: EditingSession, renderer: MetalRenderer) {
        for prepared in [editing.presentedPreview?.render, editing.placementBody?.body?.render].compactMap({ $0 }) {
            handles[prepared.identity] = PreviewWorkingSetHandle(prepared.resource)
        }
        guard let prepared = editing.presentedPreview?.render, let render = renderer.resolvePreview(prepared) else { return }
        for buffer in [render.geometry?.buffer, render.overlays?.buffer, render.translucent?.buffer, render.mask.buffer].compactMap({ $0 }) {
            buffers[ObjectIdentifier(buffer)] = PreviewWorkingSetBuffer(buffer)
        }
    }
}

private final class PreviewWorkingSetHandle {
    weak var value: PreparedPreview.Resource?
    init(_ value: PreparedPreview.Resource) { self.value = value }
}

private final class PreviewWorkingSetBuffer {
    weak var value: (any MTLBuffer)?
    init(_ value: any MTLBuffer) { self.value = value }
}
