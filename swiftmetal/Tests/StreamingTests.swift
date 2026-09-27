import XCTest
@testable import Structura

final class StreamingTests: XCTestCase {
    func testReadRegionAndCoalesceConcurrentRequests() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let columns = try await withThrowingTaskGroup(of: ChunkColumn?.self) { group in
            for _ in 0..<12 { group.addTask { try await store.read(ColumnAddress(x: 0,z: 0)) } }
            var result: [ChunkColumn] = []
            for try await column in group { if let column { result.append(column) } }
            return result
        }
        XCTAssertEqual(columns.count,12)
        XCTAssertEqual(columns.first?.sections[0]?.palette.first?.name,"minecraft:stone")
        let stats = await store.statistics()
        XCTAssertEqual(stats.reads,1); XCTAssertEqual(stats.hits,11)
        let absent = try await store.read(ColumnAddress(x: -1,z: 0))
        XCTAssertNil(absent)
    }

    func testCompletedMeshSurvivesDelayedRetainReply() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "First installation reached destination")
        let retaining = expectation(description: "Second retention captured its snapshot")
        let scene = DelayedTerrainDestination(installed: installed,retaining: retaining)
        let coordinator = TerrainCoordinator(world: world,materials: MaterialLibrary(textures: [],layers: ["stone":1]),renderer: scene,radius: 16) { _ in }
        defer { Task { await coordinator.stop(); await scene.releaseAll() } }
        await coordinator.update(position: SIMD3(8,80,8))
        await fulfillment(of: [installed],timeout: 5)
        let moved = Task { await coordinator.update(position: SIMD3(24,80,8)) }
        await fulfillment(of: [retaining],timeout: 5)
        await scene.firstInstall.open()
        for _ in 0..<400 {
            if await coordinator.statistics().loaded == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let before = await coordinator.statistics()
        XCTAssertEqual(before.loaded,1)
        await scene.retainReply.open()
        await moved.value
        let after = await coordinator.statistics()
        XCTAssertEqual(after.loaded,1)
        XCTAssertTrue(after.errors.isEmpty)
    }

    func testStopDiscardsDelayedInstallation() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "Installation started")
        let scene = DelayedTerrainDestination(installed: installed,retaining: XCTestExpectation(description: "Unused retention"))
        let coordinator = TerrainCoordinator(world: world,materials: MaterialLibrary(textures: [],layers: ["stone":1]),renderer: scene,radius: 16) { _ in }
        defer { Task { await coordinator.stop(); await scene.releaseAll() } }
        await coordinator.update(position: SIMD3(8,80,8))
        await fulfillment(of: [installed],timeout: 5)
        await coordinator.stop()
        await scene.firstInstall.open()
        let status = try await settled(coordinator)
        XCTAssertEqual(status.loaded,0)
        XCTAssertEqual(status.meshMilliseconds,0)
        XCTAssertTrue(status.errors.isEmpty)
    }

    func testFailureFromOldAreaIsDiscarded() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let installed = expectation(description: "Installation started")
        let scene = DelayedTerrainDestination(installed: installed,retaining: XCTestExpectation(description: "Second retention"),fails: true)
        let coordinator = TerrainCoordinator(world: world,materials: MaterialLibrary(textures: [],layers: ["stone":1]),renderer: scene,radius: 16) { _ in }
        defer { Task { await coordinator.stop(); await scene.releaseAll() } }
        await coordinator.update(position: SIMD3(8,80,8))
        await fulfillment(of: [installed],timeout: 5)
        await scene.retainReply.open()
        await coordinator.update(position: SIMD3(1024,80,8))
        await scene.firstInstall.open()
        let status = try await settled(coordinator)
        XCTAssertTrue(status.errors.isEmpty)
        XCTAssertEqual(status.loaded,0)
        XCTAssertEqual(status.missing,status.requested)
    }

    func testLeavingFailedAreaClearsItsError() async throws {
        let world = try fixture()
        defer { try? FileManager.default.removeItem(at: world) }
        let scene = DelayedTerrainDestination(installed: XCTestExpectation(description: "Installation"),retaining: XCTestExpectation(description: "Retention"),fails: true)
        let coordinator = TerrainCoordinator(world: world,materials: MaterialLibrary(textures: [],layers: ["stone":1]),renderer: scene,radius: 16) { _ in }
        defer { Task { await coordinator.stop(); await scene.releaseAll() } }
        await scene.releaseAll()
        await coordinator.update(position: SIMD3(8,80,8))
        let failed = try await settled(coordinator)
        XCTAssertEqual(failed.errors.count,1)
        await coordinator.update(position: SIMD3(1024,80,8))
        let moved = try await settled(coordinator)
        XCTAssertTrue(moved.errors.isEmpty)
    }

    func testCancelledQueuedWorkSkipsCalculation() async throws {
        let pool = WorkPool(name: "Cancellation test",count: 1)
        let began = expectation(description: "Worker occupied")
        let release = DispatchSemaphore(value: 0)
        let blocking = Task { try await pool.run { began.fulfill(); release.wait(); return 1 } }
        defer { release.signal() }
        await fulfillment(of: [began],timeout: 5)
        let submitted = expectation(description: "Second task submitted")
        let cancelled = expectation(description: "Cancellation returned without waiting for worker")
        let unwanted = Task {
            submitted.fulfill()
            do {
                _ = try await pool.run { XCTFail("Cancelled calculation ran"); return 2 }
                XCTFail("Cancellation returned a result")
            } catch is CancellationError { cancelled.fulfill() }
            catch { XCTFail(error.localizedDescription) }
        }
        await fulfillment(of: [submitted],timeout: 5)
        unwanted.cancel()
        await fulfillment(of: [cancelled],timeout: 5)
        release.signal()
        _ = try await blocking.value
        await unwanted.value
        let value = try await pool.run { 3 }
        XCTAssertEqual(value,3)
    }

    func testCancelledRunningWorkDiscardsLateResult() async throws {
        let pool = WorkPool(name: "Late result test",count: 1)
        let began = expectation(description: "Calculation started")
        let cancelled = expectation(description: "Cancellation returned")
        let ended = expectation(description: "Calculation finished after cancellation")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let job = Task {
            do {
                _ = try await pool.run {
                    began.fulfill(); release.wait(); ended.fulfill()
                    return 42
                }
                XCTFail("Cancelled task returned a result")
            } catch is CancellationError { cancelled.fulfill() }
            catch { XCTFail(error.localizedDescription) }
        }
        await fulfillment(of: [began],timeout: 5)
        job.cancel()
        await fulfillment(of: [cancelled],timeout: 5)
        release.signal()
        await fulfillment(of: [ended],timeout: 5)
        await job.value
        let value = try await pool.run { 7 }
        XCTAssertEqual(value,7)
    }

    private func settled(_ coordinator: TerrainCoordinator) async throws -> StreamingStatus {
        for _ in 0..<1000 {
            let status = await coordinator.statistics()
            if status.active == 0 { return status }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Streaming did not settle")
        return await coordinator.statistics()
    }

    private func fixture() throws -> URL {
        let world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-native-\(UUID().uuidString)")
        let regions = world.appendingPathComponent("region")
        try FileManager.default.createDirectory(at: regions,withIntermediateDirectories: true)
        func text(_ s: String) -> [UInt8] { [UInt8(s.utf8.count>>8),UInt8(s.utf8.count&255)]+s.utf8 }
        func int(_ n: UInt32) -> [UInt8] { [UInt8(n>>24),UInt8((n>>16)&255),UInt8((n>>8)&255),UInt8(n&255)] }
        var nbt: [UInt8] = [10,0,0]
        nbt += [3]+text("DataVersion")+int(3955)
        nbt += [3]+text("xPos")+int(0)+[3]+text("zPos")+int(0)
        nbt += [9]+text("sections")+[10]+int(1)+[1]+text("Y")+[0]
        nbt += [10]+text("block_states")+[9]+text("palette")+[10]+int(1)
        nbt += [8]+text("Name")+text("minecraft:stone")+[0,0,0,0]
        var region = Data(repeating: 0,count: 12288)
        region.replaceSubrange(0..<4,with: [0,0,2,1])
        let payload = int(UInt32(nbt.count+1))+[3]+nbt
        region.replaceSubrange(8192..<(8192+payload.count),with: payload)
        try region.write(to: regions.appendingPathComponent("r.0.0.mca"))
        return world
    }
}

private actor TestGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void,Never>] = []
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

    init(installed: XCTestExpectation,retaining: XCTestExpectation,fails: Bool = false) {
        self.installed = installed; self.retaining = retaining; self.fails = fails
    }
    func install(_ packet: TerrainPacket) async throws -> UInt64? {
        installations += 1
        if installations == 1 { installed.fulfill(); await firstInstall.wait() }
        else { await retryInstall.wait() }
        if fails { throw WorldError.invalid("Injected upload failure") }
        guard retained.contains(packet.address) else { return nil }
        resident.insert(packet.address)
        return revision
    }
    func retain(_ addresses: Set<ColumnAddress>,revision: UInt64) async -> Set<ColumnAddress> {
        self.revision = revision; retained = addresses
        resident.formIntersection(addresses)
        let snapshot = resident
        if revision == 2 { retaining.fulfill(); await retainReply.wait() }
        return snapshot
    }
    func releaseAll() async {
        await firstInstall.open(); await retainReply.open(); await retryInstall.open()
    }
}
