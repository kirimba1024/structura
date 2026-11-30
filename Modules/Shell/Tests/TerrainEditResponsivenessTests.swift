import Assets
import Document
import Formats
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class TerrainEditResponsivenessTests: XCTestCase {
    func testLeavingTheRetainedAreaCancelsRebuildAndReturnPreservesUndoRedo() async throws {
        let started = expectation(description: "Edited terrain reached publication")
        let scene = RecordingTerrainDestination()
        let destination = HeldEditTerrainDestination(scene: scene, started: started)
        let scenario = try TerrainEditFlightScenario(scene: scene, destination: destination)
        do {
            try await scenario.prepare()
            let original = try await meshes(scenario, revision: 0)
            await scenario.coordinator.invalidate(try XCTUnwrap(scenario.change))
            await fulfillment(of: [started], timeout: 5)
            await scenario.coordinator.update(position: SIMD3(2056, 80, 8))
            let departed = try await waitForTerrain(scenario.coordinator)
            let cancelled = await destination.wasCancelled
            XCTAssertTrue(cancelled)
            XCTAssertEqual(departed.loaded, 1)
            XCTAssertEqual(departed.active, 0)
            XCTAssertTrue(departed.errors.isEmpty)
            await scenario.coordinator.update(position: SIMD3(8, 80, 8))
            _ = try await waitForTerrain(scenario.coordinator)
            let changed = try await meshes(scenario, revision: 1)
            XCTAssertNotEqual(changed, original)
            let undone = try await scenario.document.undo(id: UUID())
            await scenario.coordinator.invalidate(undone)
            _ = try await waitForTerrain(scenario.coordinator)
            let restored = try await meshes(scenario, revision: 2)
            XCTAssertEqual(restored, original)
            let redone = try await scenario.document.redo(id: UUID())
            await scenario.coordinator.invalidate(redone)
            _ = try await waitForTerrain(scenario.coordinator)
            let repeated = try await meshes(scenario, revision: 3)
            XCTAssertEqual(repeated, changed)
        } catch {
            await destination.release()
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    func testNearbyMovementKeepsTheWholeEditPendingUntilPublication() async throws {
        let started = expectation(description: "Edited terrain reached publication")
        let scene = RecordingTerrainDestination()
        let destination = HeldEditTerrainDestination(scene: scene, started: started)
        let scenario = try TerrainEditFlightScenario(scene: scene, destination: destination)
        do {
            try await scenario.prepare()
            let original = try await meshes(scenario, revision: 0)
            await scenario.coordinator.invalidate(try XCTUnwrap(scenario.change))
            await fulfillment(of: [started], timeout: 5)
            await scenario.coordinator.update(position: SIMD3(24, 80, 8))
            let pending = try await meshes(scenario, revision: 0)
            let cancelled = await destination.wasCancelled
            XCTAssertFalse(cancelled)
            XCTAssertEqual(pending, original)
            await destination.release()
            let completed = try await waitForTerrain(scenario.coordinator)
            XCTAssertTrue(completed.errors.isEmpty)
            XCTAssertEqual(completed.loaded, 25)
            let changed = try await meshes(scenario, revision: 1)
            XCTAssertNotEqual(changed, original)
        } catch {
            await destination.release()
            await scenario.finish()
            throw error
        }
        await scenario.finish()
    }

    private func meshes(_ scenario: TerrainEditFlightScenario, revision: UInt64) async throws -> [ColumnAddress: [UInt32]] {
        var result: [ColumnAddress: [UInt32]] = [:]
        for z in -2...2 {
            for x in -2...2 {
                let address = ColumnAddress(x: x, z: z)
                let value = await scenario.scene.packet(address)
                let packet = try XCTUnwrap(value)
                XCTAssertEqual(packet.revision, revision)
                result[address] = packet.opaque
            }
        }
        return result
    }

    func testMeasureLeavingAnEditedArea() async throws {
        let benchmark = try ScenarioBenchmark(test: self)
        var scenario: TerrainEditFlightScenario?
        var work: [String: Int] = [:]
        try await benchmark.measure(
            "terrain-edit-teleport", fixture: Data("25 stone columns, eight sections each, remove section y1, teleport to x2048; v1".utf8),
            units: 25, cache: "warm-origin-fresh-destination-signal-readiness", budget: 2000, viewport: "none-cpu-publication",
            prepare: {
                let next = try TerrainEditFlightScenario()
                scenario = next
                try await next.prepare()
            },
            operation: {
                let scenario = try XCTUnwrap(scenario)
                await scenario.coordinator.invalidate(try XCTUnwrap(scenario.change))
                await scenario.coordinator.update(position: SIMD3(2056, 80, 8))
                return try await ScenePerformanceTests.waitForTerrain(scenario.coordinator, updates: scenario.updates)
            },
            verify: { status in
                XCTAssertTrue(status.errors.isEmpty)
                XCTAssertEqual(status.active, 0)
                XCTAssertEqual(status.loaded, 1)
                XCTAssertEqual(status.loaded + status.missing, status.requested)
                let scenario = try XCTUnwrap(scenario)
                let packet = await scenario.scene.packet(.init(x: 128, z: 0))
                XCTAssertEqual(packet?.revision, scenario.change?.revision)
                let prepared = try XCTUnwrap(scenario.prepared)
                work = [
                    "new_reads": status.readCount - prepared.readCount, "new_decodes": status.products.decodes - prepared.products.decodes,
                    "new_meshes": status.products.meshBuilds - prepared.products.meshBuilds, "retained_bytes": status.cpuBytes,
                ]
            },
            cleanup: {
                if let scenario { await scenario.finish() }
                scenario = nil
            }, counters: { work })
    }
}

@MainActor private final class TerrainEditFlightScenario {
    let world: URL
    let scene: RecordingTerrainDestination
    let coordinator: TerrainCoordinator
    let document: WorldDocument
    let updates: AsyncStream<StreamingStatus>
    private let publication: AsyncStream<StreamingStatus>.Continuation
    var change: DocumentChange?
    var prepared: StreamingStatus?

    init(scene: RecordingTerrainDestination = RecordingTerrainDestination(), destination: (any TerrainDestination)? = nil) throws {
        self.scene = scene
        world = try makeTestWorld()
        do {
            let reader = AnvilReader(world: world)
            let source = try XCTUnwrap(reader.source(.init(x: 0, z: 0)))
            var nbt = NBTReader(try AnvilReader.payload(source))
            guard case .compound(let original) = try nbt.read(), case .compound(let section) = original["sections"]?.items.first else {
                throw WorldError.invalid("Missing terrain fixture section")
            }
            var changes: [ColumnAddress: Data] = [:]
            for address in (-2...2).flatMap({ z in (-2...2).map { ColumnAddress(x: $0, z: z) } }) + [ColumnAddress(x: 128, z: 0)] {
                var fields = original
                fields["xPos"] = .int(Int32(address.x))
                fields["zPos"] = .int(Int32(address.z))
                fields["sections"] = .list(
                    type: 10,
                    (0..<8).map { y in
                        var page = section
                        page["Y"] = .byte(Int8(y))
                        return .compound(page)
                    })
                changes[address] = try NBTWriter.encode(.compound(fields))
            }
            try AnvilWriter.write(changes, to: world.appendingPathComponent("region"))
        } catch {
            try? FileManager.default.removeItem(at: world)
            throw error
        }
        let store = WorldStore(world: world)
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        let (updates, publication) = AsyncStream<StreamingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.updates = updates
        self.publication = publication
        coordinator = TerrainCoordinator(
            world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]),
            renderer: destination ?? scene, radius: 64, store: store, publish: { publication.yield($0) })
    }

    func prepare() async throws {
        await coordinator.update(position: SIMD3(8, 80, 8))
        prepared = try await ScenePerformanceTests.waitForTerrain(coordinator, updates: updates)
        XCTAssertEqual(prepared?.loaded, 25)
        change = try await document.fill(BlockSelection(.init(x: -32, y: 16, z: -32), .init(x: 47, y: 31, z: 47)), with: .air, id: UUID())
    }

    func finish() async {
        publication.finish()
        await coordinator.finish()
        try? FileManager.default.removeItem(at: world)
    }
}

private actor HeldEditTerrainDestination: TerrainDestination {
    private let scene: RecordingTerrainDestination
    private let started: XCTestExpectation
    private let gate: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private var holdsEdit = true
    private(set) var wasCancelled = false

    init(scene: RecordingTerrainDestination, started: XCTestExpectation) {
        self.scene = scene
        self.started = started
        (gate, continuation) = AsyncStream<Void>.makeStream()
    }

    func release() { continuation.finish() }

    func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) async throws -> UInt64? {
        if documentRevision > 0, holdsEdit {
            holdsEdit = false
            started.fulfill()
            for await _ in gate {}
            wasCancelled = Task.isCancelled
            try Task.checkCancellation()
        }
        return await scene.install(packets, removing: removing, documentRevision: documentRevision)
    }

    func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) async {
        await scene.invalidate(addresses, documentRevision: documentRevision)
    }

    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) async -> Set<ColumnAddress> {
        await scene.retain(addresses, revision: revision)
    }
}
