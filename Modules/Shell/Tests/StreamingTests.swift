import Assets
import Concurrency
import Document
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class StreamingTests: XCTestCase {
    func testPausedWorldKeepsItsMeshesAndDefersDirtyRebuildsUntilResume() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let scene = RecordingTerrainDestination()
        let address = ColumnAddress(x: 0, z: 0)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let coordinator = TerrainCoordinator(
            world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene, radius: 16, store: store
        ) { _ in }
        await coordinator.update(position: SIMD3(8, 30, 8))
        let before = try await waitForTerrain(coordinator)
        let packet = await scene.packet(address)
        XCTAssertEqual(before.loaded, 1)
        await coordinator.setSuspended(true)
        let change = try await document.fill(BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 1, y: 1, z: 1)), with: .air, id: UUID())
        await coordinator.invalidate(change)
        await coordinator.update(position: SIMD3(10000, 30, 10000))
        let paused = try await waitForTerrain(coordinator)
        let unchanged = await scene.packet(address)
        XCTAssertEqual(paused.products.meshBuilds, before.products.meshBuilds)
        XCTAssertEqual(unchanged?.opaque, packet?.opaque)
        XCTAssertEqual(unchanged?.revision, 0)
        await coordinator.setSuspended(false)
        let resumed = try await waitForTerrain(coordinator)
        let updated = await scene.packet(address)
        XCTAssertEqual(resumed.loaded, 1)
        XCTAssertEqual(updated?.revision, change.revision)
        XCTAssertNotEqual(updated?.opaque, packet?.opaque)
        await coordinator.finish()
    }

    func testPauseRejectsALateDeliveryAndResumeCanFinishIt() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "Installation started")
        let scene = DelayedTerrainDestination(installed: installed, retaining: XCTestExpectation(description: "Unused retention"))
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene, radius: 16) { _ in }
        defer {
            Task {
                await coordinator.stop()
                await scene.releaseAll()
            }
        }
        await coordinator.update(position: SIMD3(8, 30, 8))
        await fulfillment(of: [installed], timeout: 5)
        await coordinator.setSuspended(true)
        await scene.firstInstall.open()
        let paused = try await waitForTerrain(coordinator)
        XCTAssertEqual(paused.loaded, 0)
        XCTAssertEqual(paused.meshMilliseconds, 0)
        await scene.releaseAll()
        await coordinator.setSuspended(false)
        let resumed = try await waitForTerrain(coordinator)
        XCTAssertEqual(resumed.loaded, 1)
        XCTAssertTrue(resumed.errors.isEmpty)
    }
    @MainActor func testCancelledTerrainProgressRejectsLateDeliveryAndRetry() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = DocumentSession(options: try LaunchOptions([]))
        let installed = expectation(description: "Installation started")
        let scene = DelayedTerrainDestination(installed: installed, retaining: XCTestExpectation(description: "Unused retention"))
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: [:]), renderer: scene, radius: 16) { value in
            if !session.closing { session.show(value) }
        }
        await coordinator.update(position: SIMD3(8, 30, 8))
        await fulfillment(of: [installed], timeout: 5)
        let progress = try XCTUnwrap(session.terrainLoading)
        session.stop()
        await coordinator.stop()
        XCTAssertEqual(progress.snapshot.outcome, .cancelled)
        let endedAt = progress.snapshot.endedAt
        await scene.releaseAll()
        let cancelled = try await waitForTerrain(coordinator)
        await coordinator.retry()
        let late = await coordinator.statistics()
        XCTAssertEqual(cancelled.loaded, 0)
        XCTAssertEqual(late.readCount, cancelled.readCount)
        XCTAssertEqual(progress.snapshot.outcome, .cancelled)
        XCTAssertEqual(progress.snapshot.endedAt, endedAt)
        await coordinator.finish()
    }
    @MainActor func testFinalPublicationHasNoActiveWork() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let completed = expectation(description: "Final status after removing the last task")
        completed.assertForOverFulfill = false
        let coordinator = TerrainCoordinator(
            world: world, materials: MaterialLibrary(textures: [], layers: [:]), renderer: RecordingTerrainDestination(), radius: 16
        ) { value in
            if value.requested > 0, value.loaded + value.missing == value.requested, value.active == 0 { completed.fulfill() }
        }
        await coordinator.update(position: SIMD3(8, 30, 8))
        await fulfillment(of: [completed], timeout: 5)
        await coordinator.finish()
    }

    func testReadRegionAndCoalesceConcurrentRequests() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let columns = try await withThrowingTaskGroup(of: ChunkColumn?.self) { group in
            for _ in 0..<12 { group.addTask { try await store.read(ColumnAddress(x: 0, z: 0)) } }
            var result: [ChunkColumn] = []
            for try await column in group { if let column { result.append(column) } }
            return result
        }
        XCTAssertEqual(columns.count, 12)
        XCTAssertEqual(columns.first?.sections[0]?.palette.first?.name, "minecraft:stone")
        let stats = await store.statistics()
        XCTAssertEqual(stats.reads, 1)
        XCTAssertEqual(stats.hits, 11)
        let absent = try await store.read(ColumnAddress(x: -1, z: 0))
        XCTAssertNil(absent)
    }

    func testCompletedMeshSurvivesDelayedRetainReply() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "First installation reached destination")
        let retaining = expectation(description: "Second retention captured its snapshot")
        let scene = DelayedTerrainDestination(installed: installed, retaining: retaining)
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene, radius: 16) { _ in }
        defer {
            Task {
                await coordinator.stop()
                await scene.releaseAll()
            }
        }
        await coordinator.update(position: SIMD3(8, 80, 8))
        await fulfillment(of: [installed], timeout: 5)
        let moved = Task { await coordinator.update(position: SIMD3(24, 80, 8)) }
        await fulfillment(of: [retaining], timeout: 5)
        await scene.firstInstall.open()
        for _ in 0..<400 {
            if await coordinator.statistics().loaded == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let before = await coordinator.statistics()
        XCTAssertEqual(before.loaded, 1)
        await scene.retainReply.open()
        await moved.value
        let after = await coordinator.statistics()
        XCTAssertEqual(after.loaded, 1)
        XCTAssertTrue(after.errors.isEmpty)
    }

    func testStopDiscardsDelayedInstallation() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "Installation started")
        let scene = DelayedTerrainDestination(installed: installed, retaining: XCTestExpectation(description: "Unused retention"))
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene, radius: 16) { _ in }
        defer {
            Task {
                await coordinator.stop()
                await scene.releaseAll()
            }
        }
        await coordinator.update(position: SIMD3(8, 80, 8))
        await fulfillment(of: [installed], timeout: 5)
        await coordinator.stop()
        await scene.firstInstall.open()
        let status = try await waitForTerrain(coordinator)
        XCTAssertEqual(status.loaded, 0)
        XCTAssertEqual(status.meshMilliseconds, 0)
        XCTAssertTrue(status.errors.isEmpty)
    }

    func testFailureFromOldAreaIsDiscarded() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "Installation started")
        let scene = DelayedTerrainDestination(installed: installed, retaining: XCTestExpectation(description: "Second retention"), fails: true)
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene, radius: 16) { _ in }
        defer {
            Task {
                await coordinator.stop()
                await scene.releaseAll()
            }
        }
        await coordinator.update(position: SIMD3(8, 80, 8))
        await fulfillment(of: [installed], timeout: 5)
        await scene.retainReply.open()
        await coordinator.update(position: SIMD3(1024, 80, 8))
        await scene.firstInstall.open()
        let status = try await waitForTerrain(coordinator)
        XCTAssertTrue(status.errors.isEmpty)
        XCTAssertEqual(status.loaded, 0)
        XCTAssertEqual(status.missing, status.requested)
    }

    func testLeavingFailedAreaClearsItsError() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let scene = DelayedTerrainDestination(
            installed: XCTestExpectation(description: "Installation"), retaining: XCTestExpectation(description: "Retention"), fails: true)
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene, radius: 16) { _ in }
        defer {
            Task {
                await coordinator.stop()
                await scene.releaseAll()
            }
        }
        await scene.releaseAll()
        await coordinator.update(position: SIMD3(8, 80, 8))
        let failed = try await waitForTerrain(coordinator)
        XCTAssertEqual(failed.errors.count, 1)
        await coordinator.update(position: SIMD3(1024, 80, 8))
        let moved = try await waitForTerrain(coordinator)
        XCTAssertTrue(moved.errors.isEmpty)
    }

    func testCancelledQueuedWorkSkipsCalculation() async throws {
        let pool = WorkPool(name: "Cancellation test", count: 1)
        let began = expectation(description: "Worker occupied")
        let release = DispatchSemaphore(value: 0)
        let blocking = Task {
            try await pool.run {
                began.fulfill()
                release.wait()
                return 1
            }
        }
        defer { release.signal() }
        await fulfillment(of: [began], timeout: 5)
        let submitted = expectation(description: "Second task submitted")
        let cancelled = expectation(description: "Cancellation returned without waiting for worker")
        let unwanted = Task {
            submitted.fulfill()
            do {
                _ = try await pool.run {
                    XCTFail("Cancelled calculation ran")
                    return 2
                }
                XCTFail("Cancellation returned a result")
            } catch is CancellationError { cancelled.fulfill() } catch { XCTFail(error.localizedDescription) }
        }
        await fulfillment(of: [submitted], timeout: 5)
        unwanted.cancel()
        await fulfillment(of: [cancelled], timeout: 5)
        release.signal()
        _ = try await blocking.value
        await unwanted.value
        let value = try await pool.run { 3 }
        XCTAssertEqual(value, 3)
    }

    func testCancelledRunningWorkDiscardsLateResult() async throws {
        let pool = WorkPool(name: "Late result test", count: 1)
        let began = expectation(description: "Calculation started")
        let cancelled = expectation(description: "Cancellation returned")
        let ended = expectation(description: "Calculation finished after cancellation")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let job = Task {
            do {
                _ = try await pool.run {
                    began.fulfill()
                    release.wait()
                    ended.fulfill()
                    return 42
                }
                XCTFail("Cancelled task returned a result")
            } catch is CancellationError { cancelled.fulfill() } catch { XCTFail(error.localizedDescription) }
        }
        await fulfillment(of: [began], timeout: 5)
        job.cancel()
        await fulfillment(of: [cancelled], timeout: 5)
        release.signal()
        await fulfillment(of: [ended], timeout: 5)
        await job.value
        let value = try await pool.run { 7 }
        XCTAssertEqual(value, 7)
    }

    func testMoveRefreshesWorldMeshWithUnfinishedAndEarlyGenerationNeighbors() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let source = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(source))
        guard case .compound(let base) = try reader.read() else { return XCTFail("Expected compound") }
        var changes: [ColumnAddress: Data] = [:]
        for (x, status) in [(0, "minecraft:full"), (1, "minecraft:initialize_light"), (-1, "minecraft:carvers")] {
            var fields = base
            fields["Status"] = .string(status)
            fields["xPos"] = .int(Int32(x))
            changes[.init(x: x, z: 0)] = try NBTWriter.encode(.compound(fields))
        }
        try AnvilWriter.write(changes, to: world.appendingPathComponent("region"))
        let store = WorldStore(world: world)
        let scene = RecordingTerrainDestination()
        let materials = MaterialLibrary(textures: [], layers: ["stone": 1])
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let coordinator = TerrainCoordinator(world: world, materials: materials, renderer: scene, radius: 16, store: store) { _ in }
        await coordinator.update(position: SIMD3(8, 30, 8))
        let loaded = try await waitForTerrain(coordinator)
        XCTAssertTrue(loaded.errors.isEmpty)
        let beforePacket = await scene.packet(.init(x: 0, z: 0))
        let before = try XCTUnwrap(beforePacket)
        let partialColumn = try await document.column(.init(x: 1, z: 0))
        let partial = try XCTUnwrap(partialColumn)
        XCTAssertFalse(partial.isFullyGenerated)
        XCTAssertFalse(MapColumnVolume(partial).column().isFullyGenerated)
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let originalBytes = try Data(contentsOf: region)
        do {
            _ = try await document.fill(BlockSelection(.init(x: 16, y: 0, z: 0), .init(x: 16, y: 0, z: 0)), with: .air, id: UUID())
            XCTFail("Unfinished chunk was edited")
        } catch { XCTAssertTrue(error.localizedDescription.contains("still being generated")) }
        let selected = BlockSelection(.init(x: 1, y: 14, z: 1), .init(x: 2, y: 15, z: 2))
        let capture = try await document.readSelection(SelectionRequest(selection: selected))
        let plan = PlacementPlan(clipboard: capture.value, origin: .init(x: 6, y: 20, z: 6), source: capture)
        let moved = try await document.edit(plan.edits(), label: "Move", id: UUID())
        await coordinator.invalidate(moved)
        let refreshed = try await waitForTerrain(coordinator)
        XCTAssertTrue(refreshed.errors.isEmpty)
        let changedPacket = await scene.packet(.init(x: 0, z: 0))
        let packet = try XCTUnwrap(changedPacket)
        XCTAssertEqual(packet.revision, 1)
        XCTAssertNotEqual(packet.opaque, before.opaque)
        XCTAssertTrue(packet.opaque.contains { ($0 >> 8 & 65535) >= 2068 })
        let updatedColumn = try await document.column(.init(x: 0, z: 0))
        let updated = try XCTUnwrap(updatedColumn)
        XCTAssertEqual(updated.sections[0]?.state(1, 14, 1), .air)
        XCTAssertEqual(updated.sections[1]?.state(6, 4, 6).name, "minecraft:stone")
        let undone = try await document.undo(id: UUID())
        await coordinator.invalidate(undone)
        _ = try await waitForTerrain(coordinator)
        let restoredPacket = await scene.packet(.init(x: 0, z: 0))
        let restored = try XCTUnwrap(restoredPacket)
        XCTAssertEqual(restored.revision, 2)
        XCTAssertEqual(restored.opaque, before.opaque)
        XCTAssertEqual(try Data(contentsOf: region), originalBytes)
        await coordinator.finish()
    }

    @MainActor func testReportedNineteenByFourByThirteenMoveRefreshesAllWorldMeshesThroughUndoRedo() async throws {
        let scenario = try StreamingMoveScenario()
        defer { scenario.remove() }
        try await scenario.prepare()
        try await scenario.move()
        try await scenario.undoAndRedo()
        await scenario.coordinator.finish()
    }

}

private actor TestGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

private actor DelayedTerrainDestination: TerrainDestination {
    let firstInstall = TestGate(), retainReply = TestGate()
    private let retryInstall = TestGate()
    private let installed: XCTestExpectation, retaining: XCTestExpectation
    private var revision: UInt64 = 0
    private var retained = Set<ColumnAddress>(), resident = Set<ColumnAddress>()
    private var installations = 0
    private let fails: Bool

    init(installed: XCTestExpectation, retaining: XCTestExpectation, fails: Bool = false) {
        self.installed = installed
        self.retaining = retaining
        self.fails = fails
    }
    func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) {}
    func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) async throws -> UInt64? {
        guard let packet = packets.first else {
            resident.subtract(removing)
            return revision
        }
        installations += 1
        if installations == 1 {
            installed.fulfill()
            await firstInstall.wait()
        } else {
            await retryInstall.wait()
        }
        if fails { throw WorldError.invalid("Injected upload failure") }
        guard retained.contains(packet.address) else { return nil }
        resident.subtract(removing)
        resident.insert(packet.address)
        return revision
    }
    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) async -> Set<ColumnAddress> {
        self.revision = revision
        retained = addresses
        resident.formIntersection(addresses)
        let snapshot = resident
        if revision == 2 {
            retaining.fulfill()
            await retainReply.wait()
        }
        return snapshot
    }
    func releaseAll() async {
        await firstInstall.open()
        await retainReply.open()
        await retryInstall.open()
    }
}

extension StreamingTests {
    func testDocumentPublicationAndReorderedEditEvents() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let address = ColumnAddress(x: 0, z: 0)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        let scene = RecordingTerrainDestination()
        let coordinator = TerrainCoordinator(
            world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1, "glass": 2]),
            renderer: scene, radius: 16, store: store
        ) { _ in }
        await coordinator.update(position: SIMD3(8, 30, 8))
        _ = try await waitForTerrain(coordinator)
        let selection = BlockSelection(BlockPosition(x: 0, y: 15, z: 0), BlockPosition(x: 3, y: 17, z: 3))
        let changed = try await document.fill(selection, with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
        await coordinator.update(position: SIMD3(1024, 30, 8))
        _ = try await waitForTerrain(coordinator)
        await coordinator.update(position: SIMD3(8, 30, 8))
        _ = try await waitForTerrain(coordinator)
        let unpublished = await scene.packet(address)
        XCTAssertEqual(unpublished?.revision, 0)
        XCTAssertEqual(unpublished?.translucent, 0)
        await coordinator.invalidate(changed)
        _ = try await waitForTerrain(coordinator)
        let visible = await scene.packet(address)
        XCTAssertEqual(visible?.revision, 1)
        XCTAssertGreaterThan(visible?.translucent ?? 0, 0)
        let undone = try await document.undo(id: UUID())
        await coordinator.invalidate(undone)
        await coordinator.invalidate(changed)
        _ = try await waitForTerrain(coordinator)
        let final = await scene.packet(address)
        let status = await coordinator.statistics()
        XCTAssertEqual(final?.revision, 2)
        XCTAssertEqual(final?.translucent, 0)
        XCTAssertTrue(status.errors.isEmpty)
        await coordinator.finish()
    }
}

actor RecordingTerrainDestination: TerrainDestination {
    private var retained = Set<ColumnAddress>(), demand: UInt64 = 0
    private var required: [ColumnAddress: UInt64] = [:]
    private var installed: [ColumnAddress: (revision: UInt64, translucent: Int, opaque: [UInt32])] = [:]
    func packet(_ address: ColumnAddress) -> (revision: UInt64, translucent: Int, opaque: [UInt32])? { installed[address] }
    func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) {
        for address in addresses { required[address] = max(required[address, default: 0], documentRevision) }
    }
    func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) -> UInt64? {
        let packets = packets.filter { retained.contains($0.address) }
        let removed = removing.intersection(retained)
        guard Set(packets.map(\.address)).union(removed).allSatisfy({ documentRevision >= required[$0, default: 0] }) else { return nil }
        for packet in packets { installed[packet.address] = (documentRevision, packet.translucent.count, packet.opaque.map(\.position)) }
        for address in removed { installed[address] = nil }
        return demand
    }
    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) -> Set<ColumnAddress> {
        retained = addresses
        demand = revision
        installed = installed.filter { addresses.contains($0.key) }
        return Set(installed.keys)
    }
}

extension StreamingTests {
    func testFixedRangeMovementReusesTheInstalledTerrain() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let scene = RecordingTerrainDestination()
        let coordinator = TerrainCoordinator(world: world, materials: MaterialLibrary(textures: [], layers: ["stone": 1]), renderer: scene) { _ in }
        let position = SIMD3<Double>(8, 80, 8)
        await coordinator.update(position: position)
        let first = try await waitForTerrain(coordinator)
        XCTAssertEqual(first.requested, TerrainCoordinator.addresses(around: position, radius: 512).count)
        XCTAssertEqual(first.loaded, 1)
        await coordinator.update(position: position + SIMD3(16, 0, 0))
        let moved = try await waitForTerrain(coordinator)
        XCTAssertEqual(moved.requested, first.requested)
        XCTAssertEqual(moved.loaded, 1)
        await coordinator.update(position: position)
        let returned = try await waitForTerrain(coordinator)
        XCTAssertEqual(returned.products.meshBuilds, first.products.meshBuilds)
        XCTAssertEqual(returned.readCount, moved.readCount)
        await coordinator.finish()
    }
}
