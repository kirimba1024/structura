import Concurrency
import Diagnostics
import Document
import Inspection
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class SearchCancellationTests: XCTestCase {
    func testWholeWorldStopKeepsPartialResultsAndRejectsLateChunksFromTheOldQuery() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let gate = SearchReadGate(holding: true),probe = SearchIssueProbe()
        let document = WorldDocument(world: fixture.world,persistence: DocumentPersistence.world(fixture.world)) { try await gate.read($0) }
        let search = ObjectSearchSession(document: document)
        search.issues = probe; search.scope = .wholeWorld
        search.text = "stone"; search.kind = .blocks
        search.find(selection: nil,cells: nil,center: .zero)
        await gate.waitUntilHeld()
        let activity = try XCTUnwrap(probe.started.first)
        search.cancel()
        XCTAssertEqual(search.result?.total,1)
        XCTAssertTrue(search.status.hasPrefix("Stopped · partial"))
        search.text = "diamond"; search.kind = .inventory
        search.find(selection: nil,cells: nil,center: .zero)
        await search.waitUntilIdle()
        await gate.release()
        await probe.waitUntilEnded(activity)
        XCTAssertEqual(search.result?.total,3)
        XCTAssertEqual(search.result?.searchedColumns,3)
        XCTAssertTrue(search.resultQuery.contains("diamond"))
        XCTAssertFalse(search.status.contains("Stopped"))
        XCTAssertTrue(search.result?.matches.allSatisfy { $0.item?.identity == "minecraft:diamond" } == true)
    }

    func testWholeWorldReportsAnUnreadableRegionAndContinuesAfterAnUnreadableChunk() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try Data([1]).write(to: fixture.world.appendingPathComponent("region/r.2.0.mca"))
        let gate = SearchReadGate(holding: false,broken: 1),probe = SearchIssueProbe()
        let document = WorldDocument(world: fixture.world,persistence: DocumentPersistence.world(fixture.world)) { try await gate.read($0) }
        let search = ObjectSearchSession(document: document)
        search.issues = probe; search.scope = .wholeWorld; search.text = "stone"; search.kind = .blocks
        search.find(selection: nil,cells: nil,center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total,2)
        XCTAssertEqual(search.result?.unavailableColumns,1)
        XCTAssertTrue(search.status.contains("1 chunk unreadable"),search.status)
        XCTAssertTrue(search.status.contains("1 region unreadable"),search.status)
        XCTAssertTrue(probe.messages.contains { $0.contains("r.2.0.mca") && $0.contains("Truncated region header") })
        XCTAssertTrue(probe.messages.contains { $0.contains("chunk 1, 0") && $0.contains("Broken zlib payload") })
    }

    func testStopKeepsPartialResultsAndLateReadCannotReplaceANewerQuery() async throws {
        let gate = SearchReadGate(holding: true)
        let probe = SearchIssueProbe()
        let search = makeSearch(gate,probe: probe)
        search.text = "stone"; search.kind = .blocks
        search.find(selection: nil,cells: nil,center: .zero)
        await gate.waitUntilHeld()
        let activity = try XCTUnwrap(probe.started.first)
        XCTAssertEqual(search.result?.total,1)
        search.text = "chest"
        search.cancel()
        XCTAssertFalse(search.running)
        XCTAssertTrue(search.status.hasPrefix("Stopped · partial"))
        XCTAssertTrue(search.resultQuery.contains("stone"))
        XCTAssertEqual(search.result?.searchedColumns,1)
        XCTAssertEqual(search.result?.matches.first?.identity,"minecraft:stone")
        search.text = "diamond"; search.kind = .inventory
        search.find(selection: nil,cells: nil,center: .zero)
        XCTAssertEqual(search.result?.total,0)
        await search.waitUntilIdle()
        await gate.release()
        await probe.waitUntilEnded(activity)
        XCTAssertFalse(search.running)
        XCTAssertTrue(search.resultQuery.contains("diamond"))
        XCTAssertFalse(search.status.contains("Stopped"))
        XCTAssertEqual(search.result?.total,3)
        XCTAssertEqual(Set(search.result?.matches.map(\.id) ?? []).count,3)
    }

    func testUnreadableChunkRetainsItsAddressAndReasonInIssues() async throws {
        let gate = SearchReadGate(holding: false,broken: 1)
        let probe = SearchIssueProbe()
        let search = makeSearch(gate,probe: probe)
        search.text = "stone"; search.kind = .blocks
        search.find(selection: nil,cells: nil,center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total,2)
        XCTAssertEqual(search.result?.unavailableColumns,1)
        XCTAssertTrue(search.status.contains("1 chunk unreadable"))
        XCTAssertTrue(probe.messages.contains { $0.contains("chunk 1, 0") && $0.contains("Broken zlib payload") })
    }

    func testStreamingInventoryResultsKeepTheirExactPathsAndNearestOrder() async throws {
        let gate = SearchReadGate(holding: false)
        let probe = SearchIssueProbe()
        let search = makeSearch(gate,probe: probe)
        search.text = "diamond"; search.kind = .inventory
        search.find(selection: nil,cells: nil,center: SIMD3(40,0,0))
        await search.waitUntilIdle()
        let rows = try XCTUnwrap(search.result).matches
        XCTAssertEqual(rows.map(\.block.x),[32,16,0])
        XCTAssertEqual(rows.compactMap(\.item?.count),[3,2,1])
        XCTAssertTrue(rows.allSatisfy { $0.item?.path == [.key("Items"),.index(0)] && $0.item?.slot == 4 })
        XCTAssertEqual(search.result?.searchedColumns,3)
    }

    private func makeSearch(_ gate: SearchReadGate,probe: SearchIssueProbe) -> ObjectSearchSession {
        let bounds = BlockSelection(BlockPosition(x: 0,y: 0,z: 0),BlockPosition(x: 47,y: 0,z: 0))
        let world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-search-"+UUID().uuidString)
        let document = WorldDocument(world: world,bounds: bounds) { address in try await gate.read(address) }
        let search = ObjectSearchSession(document: document)
        search.issues = probe
        return search
    }
}

private actor SearchReadGate {
    private var holding: Bool
    private let broken: Int?
    private var held: CheckedContinuation<Void,Never>?
    private var waiters: [CheckedContinuation<Void,Never>] = []

    init(holding: Bool,broken: Int? = nil) { self.holding = holding; self.broken = broken }

    func read(_ address: ColumnAddress) async throws -> DocumentSource? {
        if holding,address.x == 1 {
            holding = false
            await withCheckedContinuation { continuation in
                held = continuation
                waiters.forEach { $0.resume() }; waiters.removeAll()
            }
        }
        try Task.checkCancellation()
        if address.x == broken { throw WorldError.invalid("Broken zlib payload") }
        let air = BlockState(name: "minecraft:air",properties: [:]),stone = BlockState(name: "minecraft:stone",properties: [:])
        var indices = [UInt16](repeating: 0,count: 4096); indices[0] = 1
        let page = SectionPage(y: 0,palette: [air,stone],indices: indices)
        let position = BlockPosition(x: address.x*16,y: 0,z: 0)
        let item = NBT.compound(["id":.string("minecraft:diamond"),"Count":.byte(Int8(address.x+1)),"Slot":.byte(4)])
        let container = BlockEntity(position: position,data: .compound(["id":.string("minecraft:chest"),"Items":.list(type: 10,[item])]))
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0:page],sourceBytes: 0,fingerprint: 0,blockEntities: [container])
        return DocumentSource(column: column,digest: Data())
    }

    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() { held?.resume(); held = nil }
}

@MainActor private final class SearchIssueProbe: IssueSink {
    let enabled = true
    private(set) var messages: [String] = []
    private(set) var started: [UUID] = []
    private var active = Set<UUID>()
    private var waiters: [UUID:[CheckedContinuation<Void,Never>]] = [:]

    func report(_ text: String,code: String,operation: String?) { messages.append(text) }
    func action(_ label: String,status: String,started: Double,details: @autoclosure () -> [String:String]) {}
    func loading(_ progress: LoadingProgress) {}
    func beginActivity(command: String,screen: String,revision: UInt64?) -> UUID? {
        let id = UUID(); started.append(id); active.insert(id); return id
    }
    func endActivity(_ id: UUID?) {
        guard let id else { return }
        active.remove(id)
        waiters.removeValue(forKey: id)?.forEach { $0.resume() }
    }
    func waitUntilEnded(_ id: UUID) async {
        guard active.contains(id) else { return }
        await withCheckedContinuation { waiters[id,default: []].append($0) }
    }
}
