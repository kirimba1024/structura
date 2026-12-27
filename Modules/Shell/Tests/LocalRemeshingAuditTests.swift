import Assets
import Diagnostics
import Document
import Formats
import Meshing
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class LocalRemeshingAuditTests: XCTestCase {
    func testOneCellEditsRebuildTheirNeighborsWithoutScalingWithUnchangedTerrain() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        try await Task.detached { try Self.populate(world) }.value
        var records: [[String: Any]] = []
        for radius in [32, 64] {
            let store = WorldStore(world: world)
            let document = WorldDocument(world: world) { try await store.documentSource($0) }
            let scene = RecordingTerrainDestination()
            let (updates, publication) = AsyncStream<StreamingStatus>.makeStream()
            let coordinator = TerrainCoordinator(
                world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene,
                radius: radius, store: store, publish: { publication.yield($0) })
            do {
                let position = SIMD3<Double>(-8, 24, -8)
                await coordinator.update(position: position)
                var previous = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
                XCTAssertEqual(previous.loaded, previous.requested)
                XCTAssertTrue(previous.errors.isEmpty)
                let point = BlockPosition(x: -1, y: 15, z: -1)
                let stableAddress = ColumnAddress(x: 1, z: -1)
                let installedStable = await scene.packet(stableAddress)
                let stable = try XCTUnwrap(installedStable)
                let initial = await document.snapshot()
                let key = Data([1, 2, 3])
                for index in 0..<12 {
                    let cpu = ScenarioBenchmark.cpuTime()
                    let energy = previewAuditCPUEnergy()
                    let began = ProcessInfo.processInfo.systemUptime
                    let change: DocumentChange
                    if index == 0 {
                        change = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
                    } else if index % 2 == 1 {
                        change = try await document.undo(id: UUID())
                    } else {
                        change = try await document.redo(id: UUID())
                    }
                    let accepted = (ProcessInfo.processInfo.systemUptime - began) * 1000
                    await coordinator.invalidate(change)
                    let ready = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
                    let completed = (ProcessInfo.processInfo.systemUptime - began) * 1000
                    let meshes = ready.products.meshBuilds - previous.products.meshBuilds
                    XCTAssertEqual(meshes, change.affected.count)
                    XCTAssertEqual(meshes, 9)
                    XCTAssertEqual(ready.products.decodes, previous.products.decodes)
                    XCTAssertEqual(ready.products.sourceReads, previous.products.sourceReads)
                    XCTAssertTrue(ready.errors.isEmpty)
                    XCTAssertEqual(ready.active, 0)
                    XCTAssertEqual(ready.loaded, ready.requested)
                    XCTAssertEqual(change.view.key(key, at: stableAddress), initial.key(key, at: stableAddress))
                    let unchanged = await scene.packet(stableAddress)
                    XCTAssertEqual(unchanged?.revision, stable.revision)
                    XCTAssertEqual(unchanged?.opaque, stable.opaque)
                    let column = try await document.column(point.column)
                    XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).isAir, index % 2 == 0)
                    let installed = await scene.packet(point.column)
                    XCTAssertEqual(installed?.revision, change.revision)
                    records.append([
                        "radius": radius, "loaded_columns": ready.loaded, "operation": index == 0 ? "Erase" : index % 2 == 1 ? "Undo" : "Redo",
                        "accepted_ms": accepted, "cpu_publication_ready_ms": completed, "process_cpu_ms": ScenarioBenchmark.cpuTime() - cpu,
                        "cpu_energy_joules": previewAuditEnergyDifference(energy) as Any? ?? NSNull(),
                        "meshes_rebuilt": meshes, "new_decodes": ready.products.decodes - previous.products.decodes,
                        "new_source_reads": ready.products.sourceReads - previous.products.sourceReads,
                        "memory_ready": ProcessMemory.read()?.fields as Any? ?? NSNull(),
                    ])
                    previous = ready
                }
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
                await coordinator.finish()
                publication.finish()
            } catch {
                await coordinator.finish()
                publication.finish()
                throw error
            }
        }
        let summaries = [32, 64].map { radius -> [String: Any] in
            let values = records.filter { $0["radius"] as? Int == radius }
            return [
                "radius": radius, "samples": values.count,
                "accepted_ms": previewAuditDistribution(values.compactMap { $0["accepted_ms"] as? Double }),
                "cpu_publication_ready_ms": previewAuditDistribution(values.compactMap { $0["cpu_publication_ready_ms"] as? Double }),
                "process_cpu_ms": previewAuditDistribution(values.compactMap { $0["process_cpu_ms"] as? Double }),
            ]
        }
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_PREVIEW_AUDIT_OUTPUT"] {
            try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
            let report: [String: Any] = [
                "scope":
                    "Debug synthetic world; one cell at negative chunk/section boundaries, CPU preparation/publication and Undo/Redo; no GPU or native input",
                "process_id": ProcessInfo.processInfo.processIdentifier, "cases": records, "summaries": summaries,
                "energy_scope": "Kernel-accounted process CPU energy; excludes GPU, display and other processes", "native_input_to_present_ms": NSNull(),
                "memory_scope": "Boundary snapshots; no operation peak", "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: output).appendingPathComponent("local-remeshing.json"))
        }
    }

    func testSingleEditCountsSectionsAtTwoWorldHeights() async throws {
        try ScenarioBenchmark.requireReleaseProfile()
        var records: [[String: Any]] = []
        let cases: [(String, BlockPosition, Int)] = [
            ("center", BlockPosition(x: -8, y: 8, z: -8), 1),
            ("face", BlockPosition(x: -1, y: 8, z: -8), 2),
            ("corner", BlockPosition(x: -1, y: 15, z: -1), 8),
        ]
        for height in [24, 64] {
            let world = try makeTestWorld()
            defer { try? FileManager.default.removeItem(at: world) }
            try await Task.detached { try Self.populate(world, height: height, columns: -2...0) }.value
            let store = WorldStore(world: world)
            let document = WorldDocument(world: world) { try await store.documentSource($0) }
            let scene = RecordingTerrainDestination()
            let (updates, publication) = AsyncStream<StreamingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let cache = TerrainCache(directory: world.appendingPathComponent("terrain-cache"), diskLimit: 2 << 20)
            let coordinator = TerrainCoordinator(
                world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene,
                radius: 32, cache: cache, store: store, publish: { publication.yield($0) })
            do {
                await coordinator.update(position: SIMD3(-8, 24, -8))
                var baseline = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
                XCTAssertEqual(baseline.loaded, 9)
                XCTAssertEqual(baseline.products.meshSections, 9 * height)
                for (location, point, sections) in cases {
                    let began = ProcessInfo.processInfo.systemUptime
                    let cpu = ScenarioBenchmark.cpuTime()
                    let erase = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
                    let accepted = (ProcessInfo.processInfo.systemUptime - began) * 1000
                    await coordinator.invalidate(erase)
                    let ready = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
                    let completed = (ProcessInfo.processInfo.systemUptime - began) * 1000
                    let cpuMilliseconds = ScenarioBenchmark.cpuTime() - cpu
                    let rebuiltColumns = ready.products.meshBuilds - baseline.products.meshBuilds
                    let evaluatedSections = ready.products.meshSections - baseline.products.meshSections
                    let reads = ready.products.sourceReads - baseline.products.sourceReads
                    let decodes = ready.products.decodes - baseline.products.decodes
                    XCTAssertEqual(erase.affected.count, 9)
                    XCTAssertEqual(rebuiltColumns, 9)
                    XCTAssertEqual(evaluatedSections, sections)
                    XCTAssertEqual(reads, 0)
                    XCTAssertEqual(decodes, 0)
                    for address in erase.affected {
                        let packet = await scene.packet(address)
                        XCTAssertEqual(packet?.revision, erase.revision)
                    }
                    let edited = try await document.column(point.column)
                    XCTAssertEqual(edited?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), .air)

                    let undo = try await document.undo(id: UUID())
                    await coordinator.invalidate(undo)
                    let restored = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
                    let undoSections = restored.products.meshSections - ready.products.meshSections
                    XCTAssertEqual(undoSections, 0)
                    XCTAssertEqual(restored.loaded, baseline.loaded)
                    XCTAssertTrue(restored.errors.isEmpty)
                    let restoredColumn = try await document.column(point.column)
                    XCTAssertEqual(restoredColumn?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name, "minecraft:stone")
                    records.append([
                        "sections_per_column": height, "edit_location": location, "rebuilt_columns": rebuiltColumns, "meshed_sections": evaluatedSections,
                        "undo_meshed_sections": undoSections, "reads": reads, "decodes": decodes,
                        "accepted_ms": accepted, "ready_ms": completed, "process_cpu_ms": cpuMilliseconds,
                    ])
                    baseline = restored
                }
                await coordinator.finish()
                publication.finish()
            } catch {
                await coordinator.finish()
                publication.finish()
                throw error
            }
        }
        if let path = ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] {
            let output = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let report: [String: Any] = [
                "scope": "Release; temporary Anvil fixture with nine solid columns; CPU terrain meshing with a retained cache and recording destination",
                "counter": "Non-air sections evaluated by the terrain mesher, including sections rejected after the halo occlusion check",
                "pid": ProcessInfo.processInfo.processIdentifier, "cases": records,
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("remeshing-sections.json"), options: .atomic)
        }
    }

    func testOverlappingEditCancelsItsDelayedReplacement() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let scene = DelayedEditReplacement(
            entered: expectation(description: "First edit ready to install"), cancelled: expectation(description: "Superseded installation cancelled"))
        let (updates, publication) = AsyncStream<StreamingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { publication.finish() }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let coordinator = TerrainCoordinator(
            world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene,
            radius: 16, store: store, publish: { publication.yield($0) })
        do {
            await coordinator.update(position: SIMD3(8, 24, 8))
            _ = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
            let point = BlockPosition(x: 0, y: 0, z: 0)
            let erase = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
            await coordinator.invalidate(erase)
            await fulfillment(of: [scene.entered], timeout: 5)
            let undo = try await document.undo(id: UUID())
            await coordinator.invalidate(undo)
            await fulfillment(of: [scene.cancelled], timeout: 5)
            await scene.installGate.release()
            let ready = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
            let attempts = await scene.attempts
            let installed = await scene.installed
            XCTAssertEqual(attempts, [0, erase.revision, undo.revision])
            XCTAssertEqual(installed, [0, undo.revision])
            XCTAssertTrue(ready.errors.isEmpty)
            await coordinator.finish()
        } catch {
            await scene.installGate.release()
            await coordinator.finish()
            throw error
        }
    }

    private nonisolated static func populate(_ world: URL, height: Int = 1, columns: ClosedRange<Int> = -6...4) throws {
        let original = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(original))
        let root = try reader.read()
        guard case .compound(let fields) = root, case .compound(let section) = fields["sections"]?.items.first else {
            throw WorldError.invalid("Missing remeshing fixture section")
        }
        let pages: [NBT] = (0..<height).map { y in
            var page = section
            page["Y"] = .byte(Int8(y))
            return .compound(page)
        }
        var changes: [ColumnAddress: Data] = [:]
        for z in columns {
            for x in columns {
                var value = fields
                value["xPos"] = .int(Int32(x))
                value["zPos"] = .int(Int32(z))
                value["sections"] = .list(type: 10, pages)
                changes[.init(x: x, z: z)] = try NBTWriter.encode(.compound(value))
            }
        }
        try AnvilWriter.write(changes, to: world.appendingPathComponent("region"))
    }
}

private actor DelayedEditReplacement: TerrainDestination {
    let entered: XCTestExpectation
    let cancelled: XCTestExpectation
    let installGate = ExecutionGate()
    private(set) var attempts: [UInt64] = []
    private(set) var installed: [UInt64] = []

    init(entered: XCTestExpectation, cancelled: XCTestExpectation) {
        self.entered = entered
        self.cancelled = cancelled
    }

    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) -> Set<ColumnAddress> { [] }
    func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) {}

    func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) async throws -> UInt64? {
        attempts.append(documentRevision)
        if documentRevision == 1 {
            entered.fulfill()
            await withTaskCancellationHandler {
                await installGate.wait()
            } onCancel: { [cancelled] in
                cancelled.fulfill()
            }
        }
        try Task.checkCancellation()
        installed.append(documentRevision)
        return 1
    }
}
