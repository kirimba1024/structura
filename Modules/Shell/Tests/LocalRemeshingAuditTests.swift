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

    private nonisolated static func populate(_ world: URL) throws {
        let original = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(original))
        let root = try reader.read()
        guard case .compound(let fields) = root, case .compound(let section) = fields["sections"]?.items.first else {
            throw WorldError.invalid("Missing remeshing fixture section")
        }
        var changes: [ColumnAddress: Data] = [:]
        for z in -6...4 {
            for x in -6...4 {
                var value = fields
                value["xPos"] = .int(Int32(x))
                value["zPos"] = .int(Int32(z))
                var page = section
                page["Y"] = .byte(0)
                value["sections"] = .list(type: 10, [.compound(page)])
                changes[.init(x: x, z: z)] = try NBTWriter.encode(.compound(value))
            }
        }
        try AnvilWriter.write(changes, to: world.appendingPathComponent("region"))
    }
}
