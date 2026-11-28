import Concurrency
import DataEditing
import Formats
import Synchronization
import TestSupport
import WorldFiles
import XCTest

@MainActor final class LazyPlayerProfileTests: XCTestCase {
    func testFiveThousandProfilesReadOnlyTheSelectedEndpointsAndKeepUnreadableRows() async throws {
        let fixture = try LazyProfilesFixture(count: 5000, readable: [0, 4999])
        defer { fixture.remove() }
        let reads = Mutex([String]())
        let worker = WorkPool(name: "Lazy profile reads", count: 1)
        let session = PlayerSession(readProfile: { reference in
            reads.withLock { $0.append(reference.id) }
            return try await worker.run { try PlayerStorage.load(reference) }
        })
        session.world = fixture.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded, session.status)
        XCTAssertEqual(session.profiles.count, 5000)
        XCTAssertEqual(session.players.count, 1)
        XCTAssertTrue(session.readIssues.isEmpty)
        XCTAssertEqual(reads.withLock { $0 }, [fixture.ids[0]])
        let match = try XCTUnwrap(session.profiles.first { $0.name == "Player4999" })
        let last = await session.choose(match.id)
        XCTAssertTrue(last, session.status)
        XCTAssertEqual(session.selected?.id, fixture.ids[4999])
        XCTAssertEqual(reads.withLock { $0 }, [fixture.ids[0], fixture.ids[4999]])
        let selectedText = session.text
        let selected = session.chosen
        let broken = await session.choose(fixture.ids[1])
        XCTAssertFalse(broken)
        XCTAssertEqual(session.chosen, selected)
        XCTAssertEqual(session.text, selectedText)
        XCTAssertEqual(session.readIssues.count, 1)
        XCTAssertEqual(session.profiles.count, 5000)
        let cached = await session.choose(fixture.ids[0])
        XCTAssertTrue(cached)
        XCTAssertEqual(reads.withLock { $0.count }, 3)
        XCTAssertEqual(try Data(contentsOf: fixture.file(4999)), fixture.original)
    }

    func testCleanProfileCacheIsBoundedWhileAppliedChangesSurviveAndSaveAllWritesThem() async throws {
        let fixture = try LazyProfilesFixture(count: 24)
        defer { fixture.remove() }
        let session = PlayerSession()
        session.world = fixture.world
        await session.reload()
        let draft = session.text.replacingOccurrences(of: "42L", with: "43L")
        session.text = draft
        try await session.acceptInventoryInput(for: fixture.ids[0])
        for id in fixture.ids.dropFirst() {
            let chosen = await session.choose(id)
            XCTAssertTrue(chosen, session.status)
        }
        XCTAssertLessThanOrEqual(session.players.count, 17)
        XCTAssertEqual(session.dirtyCount, 1)
        XCTAssertEqual(session.documentText(for: fixture.ids[0]), draft)
        let chosen = await session.choose(fixture.ids[0])
        XCTAssertTrue(chosen)
        XCTAssertEqual(session.text, draft)
        try await session.saveAll()
        XCTAssertFalse(session.hasUnsavedChanges, session.status)
        let profile = try XCTUnwrap(PlayerStorage.index(fixture.world).items.first { $0.id == fixture.ids[0] })
        XCTAssertEqual(try PlayerStorage.load(profile).player["CustomPlayer"], .long(43))
        for index in 1..<24 { XCTAssertEqual(try Data(contentsOf: fixture.file(index)), fixture.original) }
    }

    func testReturningToACachedProfileRejectsALateSelectionAndKeepsNewInput() async throws {
        let fixture = try LazyProfilesFixture(count: 2)
        defer { fixture.remove() }
        let gate = ProfileReadGate()
        let worker = WorkPool(name: "Delayed profile", count: 1)
        let session = PlayerSession(readProfile: { reference in
            if reference.id == fixture.ids[1] { await gate.hold() }
            return try await worker.run { try PlayerStorage.load(reference) }
        })
        session.world = fixture.world
        await session.reload()
        let selection = Task { await session.choose(fixture.ids[1]) }
        await gate.waitUntilHeld()
        let cached = await session.choose(fixture.ids[0])
        XCTAssertTrue(cached)
        let text = session.text.replacingOccurrences(of: "42L", with: "43L")
        session.text = text
        await gate.release()
        let installed = await selection.value
        XCTAssertFalse(installed)
        XCTAssertEqual(session.chosen, fixture.ids[0])
        XCTAssertEqual(session.text, text)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertTrue(session.hasUnacceptedInput)
        XCTAssertFalse(session.busy)
    }

    func testChangingWorldRejectsALateProfileWithoutReplacingTheNewCatalog() async throws {
        let first = try LazyProfilesFixture(count: 2)
        let second = try PlayerSaveScenario(nested: false)
        defer {
            first.remove()
            second.remove()
        }
        let gate = ProfileReadGate()
        let worker = WorkPool(name: "Previous world profile", count: 1)
        let session = PlayerSession(readProfile: { reference in
            if reference.world.path.contains(first.world.lastPathComponent), reference.id == first.ids[1] { await gate.hold() }
            return try await worker.run { try PlayerStorage.load(reference) }
        })
        session.world = first.world
        await session.reload()
        let selection = Task { await session.choose(first.ids[1]) }
        await gate.waitUntilHeld()
        session.world = second.world
        await session.reload()
        let status = session.status
        await gate.release()
        let installed = await selection.value
        XCTAssertFalse(installed)
        XCTAssertEqual(session.profiles.count, 1)
        XCTAssertEqual(session.selected?.id, second.player.id)
        XCTAssertEqual(session.status, status)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(try Data(contentsOf: second.file), second.original)
    }
}

private struct LazyProfilesFixture: Sendable {
    let scenario: PlayerSaveScenario
    let ids: [String]
    var world: URL { scenario.world }
    var original: Data { scenario.original }

    init(count: Int, readable: Set<Int>? = nil) throws {
        scenario = try PlayerSaveScenario(nested: false)
        ids = (0..<count).map { String(format: "00000000-0000-0000-0000-%012x", $0) }
        try FileManager.default.removeItem(at: scenario.file)
        for (index, id) in ids.enumerated() {
            let bytes = readable?.contains(index) == false ? Data() : scenario.original
            try bytes.write(to: scenario.file.deletingLastPathComponent().appendingPathComponent(id + ".dat"))
        }
        let names = ids.enumerated().map { ["uuid": $0.element, "name": String(format: "Player%04d", $0.offset)] }
        try JSONSerialization.data(withJSONObject: names).write(to: scenario.world.appendingPathComponent("usercache.json"))
    }

    func file(_ index: Int) -> URL { scenario.file.deletingLastPathComponent().appendingPathComponent(ids[index] + ".dat") }
    func remove() { scenario.remove() }
}

private actor ProfileReadGate {
    private var pending: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func hold() async {
        await withCheckedContinuation { continuation in
            pending = continuation
            let ready = waiters
            waiters = []
            for waiter in ready { waiter.resume() }
        }
    }

    func waitUntilHeld() async {
        if pending != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        let continuation = pending
        pending = nil
        continuation?.resume()
    }
}
