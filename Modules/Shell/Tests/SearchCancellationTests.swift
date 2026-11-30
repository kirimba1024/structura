import Combine
import Concurrency
import Diagnostics
import Document
import Inspection
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class SearchCancellationTests: XCTestCase {
    func testMeasureWorldAInventoryFirstCoverageStopAndNearbyCompletion() async throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_SEARCH_WORLD_A_OUTPUT"] else {
            throw XCTSkip("Explicit read-only Search measurement in world A")
        }
        let world = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/saves/A")
        guard FileManager.default.fileExists(atPath: world.path) else { throw XCTSkip("World A is unavailable") }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world, context: DocumentPersistence.world(world)) { try await store.documentSource($0) }
        let search = ObjectSearchSession(document: document)
        let probe = SearchIssueProbe()
        search.issues = probe
        search.text = "iron_ingot"
        search.kind = .inventory
        let center = SIMD3<Double>(-944.6, 156.5, 444.9)

        func measure(_ scope: ObjectSearchScope, stop: Bool) async throws -> [String: Any] {
            search.scope = scope
            let before = await store.statistics()
            let memory = ProcessMemory.read()
            let cpu = ScenarioBenchmark.cpuTime()
            let first = XCTestExpectation(description: "Search published its first checked column")
            var firstAt: Double?
            var firstColumns = 0
            let subscription = search.$result.dropFirst().sink { result in
                guard let result, result.searchedColumns > 0, firstAt == nil else { return }
                firstAt = ProcessInfo.processInfo.systemUptime
                firstColumns = result.searchedColumns
                first.fulfill()
            }
            defer { subscription.cancel() }
            let start = ProcessInfo.processInfo.systemUptime
            search.find(selection: nil, cells: nil, center: center)
            let ended = probe.completion(of: try XCTUnwrap(probe.started.last))
            var stoppedAt: Double?
            if stop {
                do { try await reached(first) } catch {
                    search.cancel()
                    try await reached(ended)
                    throw error
                }
                XCTAssertTrue(search.running)
                stoppedAt = ProcessInfo.processInfo.systemUptime
                search.cancel()
            }
            try await reached(ended, timeout: stop ? 5 : 30)
            await search.waitUntilIdle()
            let end = ProcessInfo.processInfo.systemUptime
            let elapsedCPU = ScenarioBenchmark.cpuTime() - cpu
            let finalMemory = ProcessMemory.read()
            let counters = await store.statistics()
            let result = try XCTUnwrap(search.result)
            let firstResult = try XCTUnwrap(firstAt)
            var sample: [String: Any] = [
                "first_coverage_ms": (firstResult - start) * 1000, "first_columns": firstColumns, "elapsed_ms": (end - start) * 1000,
                "cpu_ms": elapsedCPU, "columns": result.searchedColumns, "matches": result.total, "unfinished": result.unfinishedColumns,
                "unreadable": result.unavailableColumns, "source_reads": counters.reads - before.reads, "decodes": counters.decodes - before.decodes,
                "memory_before": memory?.fields ?? [:], "memory_after": finalMemory?.fields ?? [:],
            ]
            if let stoppedAt {
                sample["stop_to_worker_end_ms"] = (end - stoppedAt) * 1000
                XCTAssertTrue(search.status.hasPrefix("Stopped · partial"))
            }
            return sample
        }

        let worldPrefix = try await measure(.wholeWorld, stop: true)
        let nearby = try await measure(.nearby, stop: false)
        let repeated = try await measure(.nearby, stop: false)
        XCTAssertEqual(nearby["columns"] as? Int, repeated["columns"] as? Int)
        XCTAssertEqual(nearby["matches"] as? Int, repeated["matches"] as? Int)
        XCTAssertFalse(search.running)
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        let report: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier, "world": "A", "query": search.text, "center": [center.x, center.y, center.z],
            "whole_world_first_and_stop": worldPrefix, "nearby": nearby, "nearby_repeat": repeated,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: output), options: .atomic)
    }

    func testLateSuccessKeepsTheNewQueryAndTheReturnedQuerySelection() async throws {
        for returningToA in [false, true] {
            let began = expectation(description: "Old search A reached its read gate")
            let gate = SearchReadGate(holding: true, started: began, staleHeldContents: true)
            let probe = SearchIssueProbe()
            let search = makeSearch(gate, probe: probe)
            defer {
                search.cancel()
                Task {
                    await gate.release()
                    await gate.releaseAgain()
                }
            }
            search.text = "stone"
            search.kind = .blocks
            search.find(selection: nil, cells: nil, center: .zero)
            try await reached(began)
            let oldEnded = probe.completion(of: try XCTUnwrap(probe.started.first))
            search.text = "diamond"
            search.kind = .inventory
            search.find(selection: nil, cells: nil, center: .zero)
            try await finished(search, probe: probe)
            if returningToA {
                search.text = "stone"
                search.kind = .blocks
                search.find(selection: nil, cells: nil, center: .zero)
                try await finished(search, probe: probe)
            }
            search.chosen = search.rows.last
            let expected = SearchContractState(search, probe: probe)
            XCTAssertEqual(search.result?.total, 3)
            XCTAssertNotNil(search.chosen)
            await gate.release()
            try await reached(oldEnded)
            XCTAssertEqual(SearchContractState(search, probe: probe), expected)
        }
    }

    func testLateFailureCannotFinishTheNewOrReturnedPendingQueryOrPublishIssues() async throws {
        for returningToA in [false, true] {
            let began = expectation(description: "Old search A reached its read gate")
            let newestBegan = expectation(description: "Latest search reached its separate read gate")
            let gate = SearchReadGate(holding: true, started: began, holdingAgain: true, startedAgain: newestBegan)
            let probe = SearchIssueProbe()
            let search = makeSearch(gate, probe: probe)
            defer {
                search.cancel()
                Task {
                    await gate.release()
                    await gate.releaseAgain()
                }
            }
            search.text = "stone"
            search.kind = .blocks
            search.find(selection: nil, cells: nil, center: .zero)
            try await reached(began)
            let oldEnded = probe.completion(of: try XCTUnwrap(probe.started.first))
            search.text = "diamond"
            search.kind = .inventory
            if returningToA {
                search.inSelection = true
                search.find(selection: BlockSelection(.zero, .zero), cells: nil, center: .zero)
                try await finished(search, probe: probe)
                search.inSelection = false
                search.text = "stone"
                search.kind = .blocks
            }
            search.find(selection: nil, cells: nil, center: .zero)
            try await reached(newestBegan)
            let newestActivity = try XCTUnwrap(probe.started.last)
            let expected = SearchContractState(search, probe: probe)
            XCTAssertTrue(search.running)
            await gate.release(failing: true)
            try await reached(oldEnded)
            XCTAssertEqual(SearchContractState(search, probe: probe), expected)
            XCTAssertTrue(probe.isActive(newestActivity))
            await gate.releaseAgain()
            try await finished(search, probe: probe)
            XCTAssertFalse(search.running)
            XCTAssertEqual(search.result?.total, 3)
            XCTAssertTrue(probe.messages.isEmpty)
        }
    }

    func testWholeWorldStopKeepsPartialResultsAndRejectsLateChunksFromTheOldQuery() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let gate = SearchReadGate(holding: true)
        let probe = SearchIssueProbe()
        let document = WorldDocument(world: fixture.world, persistence: DocumentPersistence.world(fixture.world)) { try await gate.read($0) }
        let search = ObjectSearchSession(document: document)
        search.issues = probe
        search.scope = .wholeWorld
        search.text = "stone"
        search.kind = .blocks
        search.find(selection: nil, cells: nil, center: .zero)
        await gate.waitUntilHeld()
        let activity = try XCTUnwrap(probe.started.first)
        search.cancel()
        let searchedArea = search.resultArea
        XCTAssertEqual(searchedArea, "Saved chunks · current dimension")
        XCTAssertEqual(search.result?.total, 1)
        XCTAssertTrue(search.status.hasPrefix("Stopped · partial"))
        search.text = "diamond"
        search.kind = .inventory
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        await gate.release()
        await probe.waitUntilEnded(activity)
        XCTAssertEqual(search.result?.total, 3)
        XCTAssertEqual(search.result?.searchedColumns, 3)
        XCTAssertTrue(search.resultQuery.contains("diamond"))
        XCTAssertFalse(search.status.contains("Stopped"))
        XCTAssertTrue(search.result?.matches.allSatisfy { $0.item?.identity == "minecraft:diamond" } == true)
    }

    func testWholeWorldReportsAnUnreadableRegionAndContinuesAfterAnUnreadableChunk() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try Data([1]).write(to: fixture.world.appendingPathComponent("region/r.2.0.mca"))
        let gate = SearchReadGate(holding: false, broken: 1)
        let probe = SearchIssueProbe()
        let document = WorldDocument(world: fixture.world, persistence: DocumentPersistence.world(fixture.world)) { try await gate.read($0) }
        let search = ObjectSearchSession(document: document)
        search.issues = probe
        search.scope = .wholeWorld
        search.text = "stone"
        search.kind = .blocks
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 2)
        XCTAssertEqual(search.result?.unavailableColumns, 1)
        XCTAssertTrue(search.status.contains("1 chunk unreadable"), search.status)
        XCTAssertTrue(search.status.contains("1 region unreadable"), search.status)
        XCTAssertTrue(probe.messages.contains { $0.contains("r.2.0.mca") && $0.contains("Truncated region header") })
        XCTAssertTrue(probe.messages.contains { $0.contains("chunk 1, 0") && $0.contains("Broken zlib payload") })
    }

    func testStopKeepsPartialResultsAndLateReadCannotReplaceANewerQuery() async throws {
        let gate = SearchReadGate(holding: true)
        let probe = SearchIssueProbe()
        let search = makeSearch(gate, probe: probe)
        search.text = "stone"
        search.kind = .blocks
        search.find(selection: nil, cells: nil, center: .zero)
        await gate.waitUntilHeld()
        let activity = try XCTUnwrap(probe.started.first)
        XCTAssertEqual(search.result?.total, 1)
        search.text = "chest"
        search.cancel()
        XCTAssertFalse(search.running)
        XCTAssertTrue(search.status.hasPrefix("Stopped · partial"))
        XCTAssertTrue(search.resultQuery.contains("stone"))
        XCTAssertEqual(search.result?.searchedColumns, 1)
        XCTAssertEqual(search.result?.matches.first?.identity, "minecraft:stone")
        search.text = "diamond"
        search.kind = .inventory
        search.find(selection: nil, cells: nil, center: .zero)
        XCTAssertEqual(search.result?.total, 0)
        await search.waitUntilIdle()
        await gate.release()
        await probe.waitUntilEnded(activity)
        XCTAssertFalse(search.running)
        XCTAssertTrue(search.resultQuery.contains("diamond"))
        XCTAssertFalse(search.status.contains("Stopped"))
        XCTAssertEqual(search.result?.total, 3)
        XCTAssertEqual(Set(search.result?.matches.map(\.id) ?? []).count, 3)
    }

    func testUnreadableChunkRetainsItsAddressAndReasonInIssues() async throws {
        let gate = SearchReadGate(holding: false, broken: 1)
        let probe = SearchIssueProbe()
        let search = makeSearch(gate, probe: probe)
        search.text = "stone"
        search.kind = .blocks
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 2)
        XCTAssertEqual(search.result?.unavailableColumns, 1)
        XCTAssertTrue(search.status.contains("1 chunk unreadable"))
        XCTAssertTrue(probe.messages.contains { $0.contains("chunk 1, 0") && $0.contains("Broken zlib payload") })
    }

    func testStreamingInventoryResultsKeepTheirExactPathsAndNearestOrder() async throws {
        let gate = SearchReadGate(holding: false)
        let probe = SearchIssueProbe()
        let search = makeSearch(gate, probe: probe)
        search.text = "diamond"
        search.kind = .inventory
        search.find(selection: nil, cells: nil, center: SIMD3(40, 0, 0))
        await search.waitUntilIdle()
        let rows = try XCTUnwrap(search.result).matches
        XCTAssertEqual(rows.compactMap { $0.block?.x }, [32, 16, 0])
        XCTAssertEqual(rows.compactMap(\.item?.count), [3, 2, 1])
        XCTAssertTrue(rows.allSatisfy { $0.item?.path == [.key("Items"), .index(0)] && $0.item?.slot == 4 })
        XCTAssertEqual(search.result?.searchedColumns, 3)
    }

    private func reached(_ event: XCTestExpectation, timeout: TimeInterval = 5) async throws {
        guard await XCTWaiter.fulfillment(of: [event], timeout: timeout) == .completed else {
            throw WorldError.invalid("A search contract did not reach its gate")
        }
    }

    private func finished(_ search: ObjectSearchSession, probe: SearchIssueProbe) async throws {
        try await reached(probe.completion(of: try XCTUnwrap(probe.started.last)))
        await search.waitUntilIdle()
    }

    private func makeSearch(_ gate: SearchReadGate, probe: SearchIssueProbe) -> ObjectSearchSession {
        let bounds = BlockSelection(BlockPosition(x: 0, y: 0, z: 0), BlockPosition(x: 47, y: 0, z: 0))
        let world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-search-" + UUID().uuidString)
        let document = WorldDocument(world: world, bounds: bounds) { address in try await gate.read(address) }
        let search = ObjectSearchSession(document: document)
        search.issues = probe
        return search
    }
}

private actor SearchReadGate {
    private var holding: Bool
    private let broken: Int?
    private var held: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let started: XCTestExpectation?
    private var holdingAgain: Bool
    private let startedAgain: XCTestExpectation?
    private let staleHeldContents: Bool
    private var heldAgain: CheckedContinuation<Void, Never>?
    private var failHeldRead = false

    init(
        holding: Bool, broken: Int? = nil, started: XCTestExpectation? = nil,
        holdingAgain: Bool = false, startedAgain: XCTestExpectation? = nil, staleHeldContents: Bool = false
    ) {
        self.holding = holding
        self.broken = broken
        self.started = started
        self.holdingAgain = holdingAgain
        self.startedAgain = startedAgain
        self.staleHeldContents = staleHeldContents
    }

    func read(_ address: ColumnAddress) async throws -> DocumentSource? {
        var oldRead = false
        if holding, address.x == 1 {
            holding = false
            oldRead = true
            await withCheckedContinuation { continuation in
                held = continuation
                started?.fulfill()
                for waiter in waiters { waiter.resume() }
                waiters.removeAll()
            }
        } else if holdingAgain, address.x == 1 {
            holdingAgain = false
            await withCheckedContinuation { continuation in
                heldAgain = continuation
                startedAgain?.fulfill()
            }
        }
        if oldRead, failHeldRead { throw WorldError.invalid("Old search A failed") }
        if !oldRead || !staleHeldContents { try Task.checkCancellation() }
        if address.x == broken { throw WorldError.invalid("Broken zlib payload") }
        let air = BlockState(name: "minecraft:air", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[0] = 1
        if oldRead, staleHeldContents { indices[1] = 1 }
        let page = SectionPage(y: 0, palette: [air, stone], indices: indices)
        let position = BlockPosition(x: address.x * 16, y: 0, z: 0)
        let item = NBT.compound(["id": .string("minecraft:diamond"), "Count": .byte(Int8(address.x + 1)), "Slot": .byte(4)])
        let container = BlockEntity(position: position, data: .compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [item])]))
        let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, blockEntities: [container])
        return DocumentSource(column: column, digest: Data())
    }

    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release(failing: Bool = false) {
        failHeldRead = failing
        held?.resume()
        held = nil
    }
    func releaseAgain() {
        heldAgain?.resume()
        heldAgain = nil
    }
}

private struct SearchContractState: Equatable {
    let text: String
    let kinds: [String]
    let scope: String
    let inSelection: Bool
    let includesPlayers: Bool
    let resultQuery: String
    let resultArea: String
    let status: String
    let running: Bool
    let stale: Bool
    let page: Int
    let matches: [ObjectMatch]
    let chosen: ObjectMatch?
    let total: Int?
    let columns: Int?
    let unavailable: Int?
    let unfinished: Int?
    let issues: [String]

    @MainActor init(_ search: ObjectSearchSession, probe: SearchIssueProbe) {
        text = search.text
        kinds = search.kinds.map(\.rawValue).sorted()
        scope = search.scope.rawValue
        inSelection = search.inSelection
        includesPlayers = search.includesPlayers
        resultQuery = search.resultQuery
        resultArea = search.resultArea
        status = search.status
        running = search.running
        stale = search.stale
        page = search.page
        matches = search.result?.matches ?? []
        chosen = search.chosen
        total = search.result?.total
        columns = search.result?.searchedColumns
        unavailable = search.result?.unavailableColumns
        unfinished = search.result?.unfinishedColumns
        issues = probe.messages
    }
}

@MainActor private final class SearchIssueProbe: IssueSink {
    let enabled = true
    private(set) var messages: [String] = []
    private(set) var started: [UUID] = []
    private var active = Set<UUID>()
    private var waiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    private var completions: [UUID: [XCTestExpectation]] = [:]

    func report(_ text: String, code: String, operation: String?) { messages.append(text) }
    func action(_ label: String, status: String, started: Double, details: @autoclosure () -> [String: String]) {}
    func loading(_ progress: LoadingProgress) {}
    func beginActivity(command: String, screen: String, revision: UInt64?) -> UUID? {
        let id = UUID()
        started.append(id)
        active.insert(id)
        return id
    }
    func endActivity(_ id: UUID?) {
        guard let id else { return }
        active.remove(id)
        for waiter in waiters.removeValue(forKey: id) ?? [] { waiter.resume() }
        for completion in completions.removeValue(forKey: id) ?? [] { completion.fulfill() }
    }
    func isActive(_ id: UUID) -> Bool { active.contains(id) }
    func completion(of id: UUID) -> XCTestExpectation {
        let event = XCTestExpectation(description: "Search activity finished")
        if active.contains(id) { completions[id, default: []].append(event) } else { event.fulfill() }
        return event
    }
    func waitUntilEnded(_ id: UUID) async {
        guard active.contains(id) else { return }
        await withCheckedContinuation { waiters[id, default: []].append($0) }
    }
}
