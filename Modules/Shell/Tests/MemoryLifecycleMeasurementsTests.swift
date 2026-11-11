import Assets
import Concurrency
import Darwin
import Diagnostics
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import Synchronization
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MemoryLifecycleMeasurementsTests: XCTestCase {
    func testR512OpeningPeakIncludesResourcesGeometryAndNativeMap() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_OPENING_WORLD"] else {
            throw XCTSkip("Set STRUCTURA_OPENING_WORLD to measure the read-only R512 working set")
        }
        let world = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/private/tmp/structura-working-set-peak")
            .standardizedFileURL.resolvingSymlinksInPath()
        guard !output.pathComponents.starts(with: world.pathComponents) else {
            throw WorldError.invalid("Working-set reports must be outside the source world")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let residentBudget = UInt64(2) << 30
        let footprintBudget = UInt64(3) << 30
        let started = ProcessInfo.processInfo.systemUptime
        let (outcome, memory) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
            let materials = try await Task.detached { try TestResources.java1211Materials() }.value
            let resourcesAt = ProcessInfo.processInfo.systemUptime
            let driver = try await FullRouteMeasurementDriver(world: world, materials: materials, output: output)
            do {
                try await driver.waitForInitialTerrain()
                let coordinator = try XCTUnwrap(driver.session.coordinator)
                let terrain = await coordinator.statistics()
                guard terrain.loaded >= 1024 else {
                    throw WorldError.invalid("The R512 startup measurement needs at least 1024 ready terrain columns")
                }
                let geometryAt = ProcessInfo.processInfo.systemUptime
                let scene = try await driver.draw(action: "Initial scene")
                guard try await driver.exactReady(revision: driver.editing.documentRevision) else {
                    throw WorldError.invalid("The first R512 scene did not contain the ready document revision")
                }
                driver.session.openMap(.north)
                await driver.session.maps.waitUntilIdle()
                guard driver.session.maps.shown, driver.session.maps.frame != nil else {
                    throw WorldError.invalid("The R512 native map did not become ready")
                }
                let map = try await driver.draw(action: "Initial native map")
                let mapReport = await driver.mapReport()
                let status = await driver.editing.document.status()
                guard !status.isDirty, !driver.hasWindow, map.view == "map" else {
                    throw WorldError.invalid("The startup measurement changed its source or did not render the native map offscreen")
                }
                let encoder = JSONEncoder()
                var details: [String: Any] = [
                    "resources_ms": (resourcesAt - started) * 1000,
                    "geometry_ready_ms": (geometryAt - started) * 1000,
                    "loaded_columns": terrain.loaded, "requested_columns": terrain.requested, "cpu_terrain_bytes": terrain.cpuBytes,
                    "scene_frame": try JSONSerialization.jsonObject(with: encoder.encode(scene)),
                    "map_frame": try JSONSerialization.jsonObject(with: encoder.encode(map)),
                    "native_map": try JSONSerialization.jsonObject(with: encoder.encode(mapReport)),
                    "renderer_revision": driver.lastRendererReport["document_revision"] ?? NSNull(),
                    "pending_replacements": driver.lastRendererReport["pending_replacements"] ?? NSNull(),
                ]
                await driver.close()
                details["shutdown_ms"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
                return try JSONSerialization.data(withJSONObject: details)
            } catch {
                await driver.close()
                throw error
            }
        }
        var report: [String: Any]
        let completed: Bool
        switch outcome {
        case .success(let data):
            report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            completed = true
        case .failure(let error):
            report = ["reason": error.localizedDescription]
            completed = false
        }
        let covered =
            memory.attemptedSamples >= 2 && memory.unavailableSamples == 0 && !memory.samplingCancelled
            && memory.maximumGapMilliseconds <= 100
        let withinBudget =
            memory.maximumResidentBytes.map { $0 <= residentBudget } == true
            && memory.maximumFootprintBytes.map { $0 <= footprintBudget } == true
        report["status"] = completed && covered && withinBudget ? "complete" : "failed"
        report["scope"] = "Read-only R512 startup: resources, ready geometry, initial scene/native-map completion and shutdown; one fresh process"
        report["world"] = world.path
        report["process_id"] = ProcessInfo.processInfo.processIdentifier
        report["source_sha256"] = environment["STRUCTURA_PERFORMANCE_SOURCE_SHA256"] as Any? ?? NSNull()
        report["viewport"] = [1280, 720]
        report["memory"] = memory.fields
        report["bounds"] = ["resident_bytes": residentBudget, "footprint_bytes": footprintBudget, "maximum_sample_gap_ms": 100]
        report["limits"] = [
            "The sampled maximum is a lower bound, not the exact operation peak.",
            "OS page cache is uncontrolled; this is not a physically cold input or a causal speed comparison.",
            "No input-to-present or live window is measured. No edit or Save is submitted.",
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try await Task.detached { try data.write(to: output.appendingPathComponent("working-set-peak.json"), options: .atomic) }.value
        _ = try outcome.get()
        XCTAssertTrue(covered, "The startup memory observation has missing readings or a sampling gap above 100 ms")
        XCTAssertTrue(withinBudget, "The observed R512 working set exceeded its predeclared RSS/footprint bounds")
    }

    func testWorldAlternateCancelKeepsHistoryAndReleasesPreviousOwners() async throws {
        let first = try makeTestWorld()
        let second = try makeTestWorld()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        for world in [first, second] { try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat")) }
        let originals = try [first, second].map { try Data(contentsOf: $0.appendingPathComponent("region/r.0.0.mca")) }
        let materials = try await Task.detached { try TestResources.materials() }.value
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        do {
            session.open(first, preparedMaterials: materials)
            await session.waitForOpening()
            let texture = try texture(session)
            try await settle(session, texture: texture)
            let rows = try await alternateCycle(session, first: first, second: second, materials: materials, texture: texture)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(session.preferences.recentWorlds, [first.path, second.path])
            for (index, world) in [first, second].enumerated() {
                XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca")), originals[index])
            }
            await session.shutdown()
        } catch {
            await session.shutdown(drainRendering: false)
            throw error
        }
    }

    func testLargeWorldOpenAlternateCancelCyclesMeasureTheWholeProcess() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let environment = ProcessInfo.processInfo.environment
        guard let firstPath = environment["STRUCTURA_MEMORY_WORLD"], let secondPath = environment["STRUCTURA_MEMORY_WORLD_B"] else {
            throw XCTSkip("Provide two explicitly prepared temporary world copies")
        }
        let first = URL(fileURLWithPath: firstPath).resolvingSymlinksInPath()
        let second = URL(fileURLWithPath: secondPath).resolvingSymlinksInPath()
        guard first != second else { throw WorldError.invalid("The memory scenario needs two distinct world URLs") }
        for world in [first, second] {
            guard try Data(contentsOf: world.appendingPathComponent(".structura-memory-copy")) == Data("Structura memory measurement copy 1\n".utf8) else {
                throw WorldError.invalid("The memory measurement needs its own marked temporary world copies")
            }
        }
        let output = URL(fileURLWithPath: environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-memory-large-open")
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", output.appendingPathComponent("logs").path]))
        do {
            session.open(first, preparedMaterials: materials)
            await session.waitForOpening()
            let texture = try SceneCapture.texture(in: session, width: 1280, height: 720)
            try await settle(session, texture: texture, timeout: 180, minimumLoaded: 1024)
            var rows: [[String: Any]] = []
            for _ in 0..<3 {
                _ = try await alternateCycle(session, first: first, second: second, materials: materials, texture: texture, minimumLoaded: 1024)
            }
            let heapBefore = Self.heapFields()
            let materialCountBefore = materials.cachedMaterialCount
            let (result, observation) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
                for index in 0..<20 {
                    let started = ProcessInfo.processInfo.systemUptime
                    let opens = try await self.alternateCycle(
                        session, first: first, second: second, materials: materials, texture: texture, minimumLoaded: 1024)
                    var row = try await self.snapshot(session, index: index, returnMilliseconds: (ProcessInfo.processInfo.systemUptime - started) * 1000)
                    row["accepted_opens"] = opens
                    rows.append(row)
                }
                try await Task.sleep(for: .milliseconds(250))
                try await self.settle(session, texture: texture, timeout: 180, minimumLoaded: 1024)
                return true
            }
            let growth = observation.before.flatMap { before in
                observation.after.map { after in
                    (rss: Int64(after.residentBytes) - Int64(before.residentBytes), footprint: Int64(after.footprintBytes) - Int64(before.footprintBytes))
                }
            }
            let evaluated: Result<Bool, Error>
            do {
                _ = try result.get()
                guard let growth else { throw WorldError.invalid("Process memory totals are unavailable") }
                guard max(growth.rss, growth.footprint) <= 16 << 20 else {
                    throw WorldError.invalid("The warmed Open cycle exceeded its 16 MiB retention budget")
                }
                evaluated = .success(true)
            } catch { evaluated = .failure(error) }
            try write(
                "large-world-open-a-b-cancel", observation: observation, rows: rows, result: evaluated,
                details: [
                    "scope":
                        "Headless offscreen exact scene and GPU completion; no physical presentation; initial Open and resource loading precede observation",
                    "working_set":
                        "Two independent temporary Java worlds, R512, at least 1024 ready columns per accepted Open;40 accepted opens and20 immediate cancels after3 warmups; one prepared installed Java1.21.1 profile",
                    "viewport": [1280, 720], "retention_budget_bytes": 16 << 20,
                    "heap_before": heapBefore, "heap_after": Self.heapFields(),
                    "material_cache_entries_before": materialCountBefore, "material_cache_entries_after": materials.cachedMaterialCount,
                    "settled_rss_growth_bytes": growth?.rss as Any? ?? NSNull(), "settled_footprint_growth_bytes": growth?.footprint as Any? ?? NSNull(),
                    "cancel_guarantees": "Same document, editor, renderer, coordinator, maps, camera, selection, dirty history and Undo/Redo; no implicit Save",
                    "replacement_guarantees":
                        "Previous document, editor, renderer, coordinator and map owners release; exact terrain ready, no errors, GPU drained",
                ])
            _ = try evaluated.get()
            await session.shutdown()
        } catch {
            await session.shutdown(drainRendering: false)
            throw error
        }
    }

    func testNativeMapIsolationCycleUsesTheSharedGraphicsPathWithoutChangingTheSource() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound([
            "Data": .compound(["DataVersion": .int(3955), "DayTime": .long(6000), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])
        ])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let original = try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca"))
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let driver = try await FullRouteMeasurementDriver(
            world: world, materials: materials, output: world.appendingPathComponent("report"), width: 320, height: 180)
        do {
            XCTAssertFalse(driver.hasWindow)
            let session = driver.session
            let editing = driver.editing
            let point = BlockPosition(x: 2, y: 2, z: 2)
            editing.perform { document, id in
                try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
            }
            await editing.waitForAction()
            editing.select(BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 14, y: 14, z: 14)))
            let history = AsyncTestCheckpoint(await editing.document.history())
            let result = try await isolationCycle(session, editing: editing, texture: driver.texture, temporaryDirectory: world) {
                try await driver.draw(action: "memory-native-map", record: false)
            }
            let map = await driver.mapReport()
            let currentHistory = await editing.document.history()
            XCTAssertTrue(result.releasedPrevious)
            XCTAssertGreaterThan(map.uploads, 0)
            XCTAssertGreaterThan(map.outputTextureBytes, 0)
            XCTAssertEqual(driver.lastFrame?.view, "map")
            XCTAssertTrue(driver.frames.isEmpty)
            XCTAssertEqual(currentHistory, history.value)
            XCTAssertTrue(editing.statusModel.isDirty)
            XCTAssertEqual(try Data(contentsOf: world.appendingPathComponent("region/r.0.0.mca")), original)
            await driver.close()
        } catch {
            await driver.close()
            throw error
        }
    }

    func testLargeWorldNativeMapIsolationCyclesMeasureTheWholeProcess() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MEMORY_WORLD"] else {
            throw XCTSkip("Provide an explicitly prepared temporary world copy")
        }
        let world = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard try Data(contentsOf: world.appendingPathComponent(".structura-memory-copy")) == Data("Structura memory measurement copy 1\n".utf8) else {
            throw WorldError.invalid("The memory measurement needs its own marked temporary world copy")
        }
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-memory-large")
        let copies = output.appendingPathComponent("isolated-saves")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let driver = try await FullRouteMeasurementDriver(world: world, materials: materials, output: output)
        do {
            guard !driver.hasWindow else { throw WorldError.invalid("The memory scenario must remain offscreen") }
            try await driver.waitForInitialTerrain()
            let actions = FullRouteActionDriver(graphics: driver)
            try await actions.prepare()
            try await driver.waitForInitialTerrain()
            let session = driver.session
            let editing = driver.editing
            let area = try XCTUnwrap(actions.region)
            session.maps.radius = 31.5
            let point = area.lower + SIMD3(1, 1, 1)
            editing.perform { document, id in
                try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
            }
            await editing.waitForAction()
            editing.select(area)
            let history = AsyncTestCheckpoint(await editing.document.history())
            let camera = AsyncTestCheckpoint(session.cameraPresentation)
            let coordinator = try XCTUnwrap(session.coordinator)
            let initial = await coordinator.statistics()
            guard initial.loaded >= 1024 else { throw WorldError.invalid("The large memory scenario needs at least 1024 ready terrain columns") }
            var rows: [[String: Any]] = []
            for _ in 0..<3 {
                _ = try await isolationCycle(session, editing: editing, texture: driver.texture, temporaryDirectory: copies) {
                    try await driver.draw(action: "memory-native-map", record: false)
                }
            }
            let (result, observation) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
                for index in 0..<20 {
                    let returned = try await self.isolationCycle(session, editing: editing, texture: driver.texture, temporaryDirectory: copies) {
                        try await driver.draw(action: "memory-native-map", record: false)
                    }
                    let currentHistory = await editing.document.history()
                    guard currentHistory == history.value, session.cameraPresentation == camera.value, editing.statusModel.isDirty,
                        driver.lastFrame?.view == "map", driver.frames.isEmpty
                    else { throw WorldError.invalid("The memory cycle changed its source state or retained frame history") }
                    let map = await driver.mapReport()
                    guard map.uploads > 0, map.outputTextureBytes > 0 else {
                        throw WorldError.invalid("The native map did not allocate and upload its real texture")
                    }
                    var row = try await self.snapshot(session, index: index, returnMilliseconds: returned.milliseconds)
                    row["isolated_geometry_bytes"] = returned.isolatedBytes
                    row["device_allocated_at_isolation"] = returned.deviceBytes as Any? ?? NSNull()
                    row["capture_ready_ms"] = returned.captureMilliseconds
                    row["temporary_structure_save_ms"] = returned.saveMilliseconds
                    row["previous_copy_released"] = returned.releasedPrevious
                    row["native_map"] = [
                        "uploads": map.uploads, "texture_allocations": map.textureAllocations, "cumulative_uploaded_bytes": map.uploadedBytes,
                        "last_upload_bytes": map.lastUploadBytes, "output_texture_allocated_bytes": map.outputTextureBytes,
                    ]
                    rows.append(row)
                }
                try await Task.sleep(for: .milliseconds(250))
                try await self.settle(session, texture: driver.texture)
                return true
            }
            let growth = observation.before.flatMap { before in
                observation.after.map { after in
                    (rss: Int64(after.residentBytes) - Int64(before.residentBytes), footprint: Int64(after.footprintBytes) - Int64(before.footprintBytes))
                }
            }
            let evaluated: Result<Bool, Error>
            do {
                _ = try result.get()
                guard let growth else { throw WorldError.invalid("Process memory totals are unavailable") }
                guard max(growth.rss, growth.footprint) <= 16 << 20 else {
                    throw WorldError.invalid("The warmed memory cycle exceeded its 16 MiB retention budget")
                }
                evaluated = .success(true)
            } catch { evaluated = .failure(error) }
            try write(
                "large-world-native-map-isolation", observation: observation, rows: rows, result: evaluated,
                details: [
                    "scope":
                        "Headless offscreen full scene, independent child GPU drain and real native map prepare/encode/completion; no physical presentation",
                    "working_set":
                        "R512 temporary Java world, at least 1024 ready columns,43×22×28 independent capture,23 temporary saves, one retained copy; source Undo and camera preserved",
                    "viewport": [1280, 720], "child_viewport": [128, 128], "native_map_radius_chunks": 31.5,
                    "ready_columns_before_warmup": initial.loaded, "requested_columns_before_warmup": initial.requested, "retention_budget_bytes": 16 << 20,
                    "settled_rss_growth_bytes": growth?.rss as Any? ?? NSNull(), "settled_footprint_growth_bytes": growth?.footprint as Any? ?? NSNull(),
                    "native_map_bytes_scope":
                        "Output texture allocation is resident resource data; cumulative uploaded bytes are traffic, not retained memory; GPU and process totals are not summed",
                ])
            _ = try evaluated.get()
            editing.undo()
            await editing.waitForAction()
            editing.redo()
            await editing.waitForAction()
            let restoredHistory = await editing.document.history()
            XCTAssertEqual(restoredHistory, history.value)
            await driver.close()
        } catch {
            await driver.close()
            throw error
        }
    }

    func testTwentyIsolationMapReturnCyclesMeasureTheWholeProcess() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound([
            "Data": .compound(["DataVersion": .int(3955), "DayTime": .long(6000), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])
        ])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        do {
            let materials = try TestResources.materials()
            session.open(world, preparedMaterials: materials)
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing)
            let document = editing.document
            let texture = try texture(session)
            let point = BlockPosition(x: 2, y: 2, z: 2)
            editing.perform { document, id in
                try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
            }
            await editing.waitForAction()
            editing.select(BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 14, y: 14, z: 14)))
            let history = AsyncTestCheckpoint(await document.history())
            let camera = AsyncTestCheckpoint(session.cameraPresentation)
            session.interactionHistory?.flush()
            let entry = try XCTUnwrap(editing.statusModel.history.entries.first { $0.commandID == history.value.entries.last?.commandID })
            var rows: [[String: Any]] = []
            for _ in 0..<3 { _ = try await isolationCycle(session, editing: editing, texture: texture, temporaryDirectory: world) }
            let (result, observation) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
                for index in 0..<20 {
                    let returned = try await self.isolationCycle(session, editing: editing, texture: texture, temporaryDirectory: world)
                    guard session.editing === editing, editing.document === document else { throw WorldError.invalid("Isolation replaced its source document") }
                    guard await document.history() == history.value else { throw WorldError.invalid("Isolation changed source data history") }
                    guard session.cameraPresentation == camera.value else { throw WorldError.invalid("Isolation changed its return camera") }
                    guard editing.isolation == nil else { throw WorldError.invalid("Isolation left the source clipped") }
                    var row = try await self.snapshot(session, index: index, returnMilliseconds: returned.milliseconds)
                    row["isolated_geometry_bytes"] = returned.isolatedBytes
                    row["device_allocated_at_isolation"] = returned.deviceBytes as Any? ?? NSNull()
                    row["capture_ready_ms"] = returned.captureMilliseconds
                    row["temporary_structure_save_ms"] = returned.saveMilliseconds
                    row["previous_copy_released"] = returned.releasedPrevious
                    rows.append(row)
                }
                try await Task.sleep(for: .milliseconds(250))
                try await self.settle(session, texture: texture)
                return true
            }
            try write("isolation-map-return", observation: observation, rows: rows, result: result)
            _ = try result.get()
            XCTAssertEqual(try Data(contentsOf: file), original)
            editing.restoreHistory(to: entry.index - 1)
            await editing.waitForAction()
            let undone = try await document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(undone.state(.zero)?.name, "minecraft:stone")
            editing.redo()
            await editing.waitForAction()
            let redone = try await document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(redone.state(.zero)?.name, "minecraft:glass")
            await session.shutdown()
        } catch {
            await session.shutdown(drainRendering: false)
            throw error
        }
    }

    func testTwentyOpenAlternateCancelCyclesReleasePreviousOwners() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let fixture = try EditorFeedbackFixture(size: SIMD3(43, 22, 28))
        defer { fixture.remove() }
        let second = fixture.root.appendingPathComponent("second.nbt")
        try StructureFormat.write(fixture.value, to: second)
        let original = try Data(contentsOf: fixture.file)
        let other = try Data(contentsOf: second)
        await fixture.open()
        let session = fixture.session
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        let texture = try texture(session)
        do {
            var rows: [[String: Any]] = []
            for _ in 0..<3 { try await alternateCycle(session, first: fixture.file, second: second, materials: materials, texture: texture) }
            let (result, observation) = await ProcessMemory.observing(every: .milliseconds(10)) { @MainActor in
                for index in 0..<20 {
                    let started = ProcessInfo.processInfo.systemUptime
                    try await self.alternateCycle(session, first: fixture.file, second: second, materials: materials, texture: texture)
                    rows.append(try await self.snapshot(session, index: index, returnMilliseconds: (ProcessInfo.processInfo.systemUptime - started) * 1000))
                }
                try await Task.sleep(for: .milliseconds(250))
                try await self.settle(session, texture: texture)
                return true
            }
            try write("open-a-b-cancel", observation: observation, rows: rows, result: result)
            _ = try result.get()
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            XCTAssertEqual(try Data(contentsOf: second), other)
            await session.shutdown()
        } catch {
            await session.shutdown(drainRendering: false)
            throw error
        }
    }

    private func isolationCycle(
        _ session: DocumentSession, editing: EditingSession, texture: any MTLTexture, temporaryDirectory: URL, drawMap: @MainActor () async throws -> Void = {}
    ) async throws -> (
        milliseconds: Double, isolatedBytes: Int, deviceBytes: Int?, captureMilliseconds: Double, saveMilliseconds: Double, releasedPrevious: Bool
    ) {
        weak let previous = session.workshop.editor
        weak let previousEditing = previous?.editing
        weak let previousRenderer = previous?.renderer
        let captureStarted = ProcessInfo.processInfo.systemUptime
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        guard child.isIsolatedWorkspace, copy.document !== editing.document, child.renderer !== session.renderer,
            copy.isolatedTerrain != nil, copy.isNewStructure
        else { throw WorldError.invalid("Isolation did not prepare an independent editor and renderer") }
        let captureMilliseconds = (ProcessInfo.processInfo.systemUptime - captureStarted) * 1000
        let releasedDeadline = ProcessInfo.processInfo.systemUptime + 5
        while previous != nil || previousEditing != nil || previousRenderer != nil, ProcessInfo.processInfo.systemUptime < releasedDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard previous == nil, previousEditing == nil, previousRenderer == nil else {
            throw WorldError.invalid("Previous isolated editor or renderer remained after replacement")
        }
        let isolatedBytes = try XCTUnwrap(copy.isolatedTerrain?.byteCount)
        let childTexture = try self.texture(child)
        let deviceBytes = child.device.map { Int($0.currentAllocatedSize) }
        try await settle(session, texture: texture)
        let coordinator = try XCTUnwrap(session.coordinator)
        let paused = await coordinator.statistics()
        try await settle(child, texture: childTexture)
        let saveStarted = ProcessInfo.processInfo.systemUptime
        let destination = temporaryDirectory.appendingPathComponent("memory-isolation-" + UUID().uuidString + ".nbt")
        try await copy.saveAccepted(refreshView: false, destination: destination)
        let saveMilliseconds = (ProcessInfo.processInfo.systemUptime - saveStarted) * 1000
        guard !copy.hasUnsavedChanges, !copy.isNewStructure,
            try StructureFormat.read(destination).state(.init(x: 1, y: 1, z: 1))?.name == "minecraft:glass"
        else {
            throw WorldError.invalid("The isolated copy was not saved to its temporary destination")
        }
        let stillPaused = await coordinator.statistics()
        guard stillPaused.active == 0, stillPaused.products.meshBuilds == paused.products.meshBuilds, stillPaused.readCount == paused.readCount else {
            throw WorldError.invalid("The hidden source continued terrain work during independent isolation")
        }
        let started = ProcessInfo.processInfo.systemUptime
        child.showWorld()
        guard session.workshop.activeEditor == nil, session.workshop.editor === child, copy.isolation != nil,
            session.editing === editing, editing.isolatedTerrain == nil
        else { throw WorldError.invalid("Return lost the isolated copy or changed its source") }
        session.openMap(.north)
        await session.maps.waitUntilIdle()
        guard session.maps.shown, session.maps.frame != nil else { throw WorldError.invalid("The source map did not become ready after isolation") }
        try await drawMap()
        session.escapeWorkspace()
        try await settle(session, texture: texture)
        guard !session.maps.shown, editing.isolatedTerrain == nil else { throw WorldError.invalid("Return did not restore the source scene") }
        return ((ProcessInfo.processInfo.systemUptime - started) * 1000, isolatedBytes, deviceBytes, captureMilliseconds, saveMilliseconds, true)
    }

    @discardableResult private func alternateCycle(
        _ session: DocumentSession, first: URL, second: URL, materials: MaterialLibrary, texture: any MTLTexture, minimumLoaded: Int = 0
    ) async throws -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for file in [second, first] {
            weak let previous = session.editing
            weak let document = previous?.document
            weak let renderer = session.renderer
            weak let coordinator = session.coordinator
            weak let maps = session.maps
            let oldGeometry = try await geometryBytes(session)
            let started = ProcessInfo.processInfo.systemUptime
            session.open(file, preparedMaterials: materials)
            await session.waitForOpening()
            let openedMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
            let editing = try XCTUnwrap(session.editing, session.details)
            let actual = await editing.document.persistence?.url
            guard actual?.resolvingSymlinksInPath() == file.resolvingSymlinksInPath(), editing !== previous else {
                throw WorldError.invalid("Open did not accept its new document: " + session.details)
            }
            try await settle(session, texture: texture, timeout: minimumLoaded > 0 ? 180 : 5, minimumLoaded: minimumLoaded)
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            while previous != nil || document != nil || renderer != nil || coordinator != nil || maps != nil, ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard previous == nil, document == nil, renderer == nil, coordinator == nil, maps == nil else {
                throw WorldError.invalid("Previous document, editor, renderer, coordinator or maps remained after replacement")
            }
            let terrain = await session.coordinator?.statistics()
            rows.append([
                "world": file.path, "open_ms": openedMilliseconds, "exact_ready_and_release_ms": (ProcessInfo.processInfo.systemUptime - started) * 1000,
                "old_geometry_bytes": oldGeometry, "new_geometry_bytes": try await geometryBytes(session), "previous_owners_released": true,
                "loaded_columns": terrain?.loaded as Any? ?? NSNull(), "requested_columns": terrain?.requested as Any? ?? NSNull(),
            ])
        }
        let current = try XCTUnwrap(session.editing)
        let renderer = session.renderer
        let coordinator = session.coordinator
        let maps = session.maps
        let point =
            current.documentBounds?.lower
            ?? BlockPosition(
                x: Int(floor(session.camera.position.x)),
                y: min(session.heightRange.upperBound, max(session.heightRange.lowerBound, Int(floor(session.camera.position.y)))),
                z: Int(floor(session.camera.position.z)))
        let area = BlockSelection(point, point)
        let before = try await current.document.readSelection(area)
        let replacement = BlockState(name: before.state(.zero)?.name == "minecraft:glass" ? "minecraft:gold_block" : "minecraft:glass", properties: [:])
        current.perform { document, id in try await document.fill(area, with: replacement, id: id) }
        await current.waitForAction()
        current.select(area)
        await current.waitForSelection()
        let history = AsyncTestCheckpoint(await current.document.history())
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        guard current.statusModel.isDirty, history.value.cursor > 0 else { throw WorldError.invalid("The cancelled Open needs unsaved history") }
        session.interactionHistory?.flush()
        let entry = try XCTUnwrap(current.statusModel.history.entries.first { $0.commandID == history.value.entries.last?.commandID })
        current.replacePreview(.edit(RegionEdit(selection: area, state: .air), label: "R2 retained preview"), accepting: current.pendingNBTDraft)
        session.open(second, preparedMaterials: materials)
        session.cancelOpening()
        await session.waitForOpening()
        let after = await current.document.history()
        guard session.editing === current, session.renderer === renderer, session.coordinator === coordinator, session.maps === maps,
            session.cameraPresentation == camera.value, current.selection == area, after == history.value, current.statusModel.isDirty,
            current.preview?.label == "R2 retained preview", current.preview?.selection == area,
            session.openingStage == nil, session.openingFailure == nil
        else { throw WorldError.invalid("Cancel changed the current document, preview, camera, selection or history") }
        current.replacePreview(nil, accepting: nil)
        current.restoreHistory(to: entry.index - 1)
        await current.waitForAction()
        let undone = try await current.document.readSelection(area)
        guard undone.state(.zero) == before.state(.zero) else { throw WorldError.invalid("Undo was lost after Cancel") }
        current.redo()
        await current.waitForAction()
        let redone = try await current.document.readSelection(area)
        let restored = await current.document.history()
        guard redone.state(.zero) == replacement, restored == history.value else { throw WorldError.invalid("Redo was lost after Cancel") }
        try await settle(session, texture: texture, timeout: minimumLoaded > 0 ? 180 : 5, minimumLoaded: minimumLoaded)
        return rows
    }

    private func geometryBytes(_ session: DocumentSession) async throws -> Int {
        let data = await session.renderer?.report()
        let report = try JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any]
        return try XCTUnwrap(report?["gpu_geometry_bytes"] as? Int)
    }

    private func settle(_ session: DocumentSession, texture: any MTLTexture, timeout: Double = 5, minimumLoaded: Int = 0) async throws {
        let editing = try XCTUnwrap(session.editing)
        let renderer = try XCTUnwrap(session.renderer)
        await session.terrainDemand.wait()
        await editing.waitForDataChange()
        await editing.waitForSelection()
        await editing.isolationWork.wait()
        await editing.previewWork.wait()
        await editing.projections.waitUntilIdle()
        await session.maps.waitUntilIdle()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while let coordinator = session.coordinator {
            let status = await coordinator.statistics()
            if status.active == 0 {
                guard status.failed == 0, status.errors.isEmpty else {
                    throw WorldError.invalid("Terrain drain failed: " + status.errors.joined(separator: "; "))
                }
                let hidden = session.workshop.activeEditor.map { $0 !== session } ?? false
                if hidden || editing.isolation != nil || status.loaded + status.missing == status.requested {
                    guard status.loaded >= minimumLoaded else { throw WorldError.invalid("The memory scenario did not load its required terrain columns") }
                    break
                }
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw WorldError.invalid(
                    "Terrain drain timed out: \(status.loaded) loaded, \(status.missing) missing, \(status.requested) requested, \(status.active) active")
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        var frame = DrawableFrame(
            texture: texture,
            camera: CameraSnapshot(
                position: session.camera.position, forward: SIMD3<Float>(session.camera.forward), aspect: Float(texture.width) / Float(texture.height),
                inputAt: nil), preview: renderer.resolvePreview(editing.presentedPreview?.render))
        frame.isolation = editing.isolationMask?.extent ?? editing.isolation
        frame.isolatedTerrain = renderer.resolveIsolation(editing.isolatedTerrain)
        frame.worldEnvironment = session.sceneEnvironment
        frame.dimensionID = session.sceneDimension
        let completion = MemoryFrameCompletion()
        await renderer.draw(frame) { _, error in completion.finish(error) }
        let gpuDeadline = ProcessInfo.processInfo.systemUptime + 5
        while true {
            let data = await renderer.report()
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            if completion.finished, report["gpu_in_flight"] as? Int == 0, report["pending_replacements"] as? Int == 0 {
                if let error = completion.error { throw WorldError.invalid(error) }
                if let error = report["capture_or_gpu_error"] as? String { throw WorldError.invalid(error) }
                break
            }
            guard ProcessInfo.processInfo.systemUptime < gpuDeadline else { throw WorldError.invalid("GPU drain timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func snapshot(_ session: DocumentSession, index: Int, returnMilliseconds: Double) async throws -> [String: Any] {
        let memory = await Task.detached(priority: .utility) { ProcessMemory.read() }.value
        let renderer = try XCTUnwrap(session.renderer)
        let data = await renderer.report()
        let mapData = try await session.maps.diagnostics()
        let report = try JSONSerialization.jsonObject(with: data)
        let maps = try JSONSerialization.jsonObject(with: mapData)
        let execution = WorkScheduler.shared.statistics
        let terrain = await session.coordinator?.statistics()
        return [
            "cycle": index + 1, "ready_ms": returnMilliseconds, "process_memory": memory?.fields as Any? ?? NSNull(),
            "heap": Self.heapFields(),
            "device_allocated_bytes": session.device?.currentAllocatedSize as Any? ?? NSNull(), "renderer": report, "maps": maps,
            "document_sessions": session.application.documentSessions.count,
            "terrain": [
                "active": terrain?.active as Any? ?? NSNull(), "loaded": terrain?.loaded as Any? ?? NSNull(), "missing": terrain?.missing as Any? ?? NSNull(),
                "requested": terrain?.requested as Any? ?? NSNull(),
            ],
            "queues": ["running": execution.running, "waiting": execution.waiting, "files": session.editing?.files.outstanding as Any? ?? NSNull()],
        ]
    }

    private nonisolated static func heapFields() -> [String: UInt64] {
        var value = malloc_statistics_t()
        malloc_zone_statistics(nil, &value)
        return [
            "blocks_in_use": UInt64(value.blocks_in_use), "size_in_use": UInt64(value.size_in_use),
            "max_size_in_use": UInt64(value.max_size_in_use), "size_allocated": UInt64(value.size_allocated),
        ]
    }

    private func texture(_ session: DocumentSession) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return try XCTUnwrap(session.device?.makeTexture(descriptor: descriptor))
    }

    private func write(_ name: String, observation: ProcessMemoryObservation, rows: [[String: Any]], result: Result<Bool, Error>, details: [String: Any] = [:])
        throws
    {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-memory-lifecycle")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var report: [String: Any] = [
            "scenario": name, "cycles": 20, "warmup_cycles": 3, "sampling": observation.fields, "cycles_after_ready": rows,
            "scope": "Headless offscreen scene and CPU map; no native map view texture or live presentation; process totals are not owner sums",
            "process_id": ProcessInfo.processInfo.processIdentifier, "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "thermal_state_after": ProcessInfo.processInfo.thermalState.rawValue, "viewport": [128, 128], "configuration": "Release",
        ]
        report["working_set"] =
            name == "isolation-map-return"
            ? "One 16x16x16 section, one source glass edit and 14x14x14 independent capture; each copy explicitly saved to a temporary file before replacement; previous editor and renderer release checked, one saved copy retained; source Undo/Redo and bytes checked"
            : "Two 43x22x28 structures with chest and two entities; 40 successful opens and 20 immediate cancellations after warmup; prior editor/renderer release checked"
        if name == "isolation-map-return" {
            report["ready_scope"] = "Return from the independent copy, prepare the source north map, then restore and drain the source scene"
            report["save_scope"] = "Explicit temporary structure Save is measured separately from capture and return; included in process-memory observation"
        }
        report.merge(details) { _, value in value }
        switch result {
        case .success: report["status"] = "complete"
        case .failure(let error):
            report["status"] = "failed"
            report["reason"] = error.localizedDescription
        }
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(
            to: directory.appendingPathComponent(name + ".json"), options: .atomic)
    }
}

private final class MemoryFrameCompletion: Sendable {
    private struct State {
        var finished = false
        var error: String?
    }
    private let state = Mutex(State())
    var finished: Bool { state.withLock { $0.finished } }
    var error: String? { state.withLock { $0.error } }
    func finish(_ error: String?) {
        state.withLock {
            $0.finished = true
            $0.error = error
        }
    }
}
