import Concurrency
import DataEditing
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerCatalogOwnershipTests: XCTestCase {
    func testInspectingAnotherProfileKeepsTheActiveInputAndDoesNotExpandTheDocumentCache() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        try scenario.original.write(to: file)
        let players = PlayerSession()
        players.world = scenario.world
        await players.reload()
        await players.choose(scenario.player.id)
        players.text = try SNBT.encode(scenario.updated)
        let input = players.text
        let ids = players.players.map(\.id)
        let other = try XCTUnwrap(players.profiles.first { $0.id != scenario.player.id })
        let inspected = try await players.inspectProfile(other.id)
        XCTAssertEqual(inspected.id, other.id)
        XCTAssertEqual(players.chosen, scenario.player.id)
        XCTAssertEqual(players.text, input)
        XCTAssertTrue(players.hasUnacceptedInput)
        XCTAssertEqual(players.players.map(\.id), ids)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        XCTAssertEqual(try Data(contentsOf: file), scenario.original)
    }

    func testInspectionShowsAcceptedDataWithoutAcceptingTheCurrentRawInput() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.reload()
        players.text = try SNBT.encode(scenario.updated)
        try await players.acceptInventoryInput(for: scenario.player.id)
        players.text = players.text.replacingOccurrences(of: "42L", with: "43L")
        let input = players.text
        let inspected = try await players.inspectProfile(scenario.player.id)
        XCTAssertEqual(inspected.player, scenario.updated)
        XCTAssertEqual(players.text, input)
        XCTAssertTrue(players.hasUnacceptedInput)
        XCTAssertTrue(players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testInspectionRejectsAnOldWorldsResultAndErrorWithoutChangingTheNewProfile() async throws {
        for failing in [false, true] {
            let scenario = try PlayerSaveScenario(nested: false)
            let next = try PlayerSaveScenario(nested: false)
            defer {
                scenario.remove()
                next.remove()
            }
            let second = "22345678-1234-1234-1234-123456789abc"
            try scenario.original.write(to: scenario.file.deletingLastPathComponent().appendingPathComponent(second + ".dat"))
            let gate = CatalogProfileGate()
            let worker = WorkPool(name: "Profile inspection test", count: 1)
            let players = PlayerSession(readProfile: { reference in
                if reference.id == second {
                    await gate.wait()
                    if failing { throw WorldError.invalid("Old profile failure") }
                }
                return try await worker.run { try PlayerStorage.load(reference) }
            })
            players.world = scenario.world
            await players.reload()
            let inspection = Task { try await players.inspectProfile(second) }
            await gate.waitUntilStarted()
            players.world = next.world
            await players.reload()
            let current = players.text
            await gate.release()
            do {
                _ = try await inspection.value
                XCTFail("An old profile lookup must be cancelled")
            } catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(players.world, next.world)
            XCTAssertEqual(players.text, current)
            XCTAssertEqual(players.chosen, next.player.id)
            XCTAssertTrue(players.readIssues.isEmpty)
        }
    }

    func testClosingTheOriginRejectsALateProfileActivation() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let second = "22345678-1234-1234-1234-123456789abc"
        try scenario.original.write(to: scenario.file.deletingLastPathComponent().appendingPathComponent(second + ".dat"))
        let gate = CatalogProfileGate()
        let worker = WorkPool(name: "Profile activation test", count: 1)
        let players = PlayerSession(readProfile: { reference in
            if reference.id == second { await gate.wait() }
            return try await worker.run { try PlayerStorage.load(reference) }
        })
        players.world = scenario.world
        await players.reload()
        players.text = try SNBT.encode(scenario.updated)
        let input = players.text
        var current = true
        let choosing = Task { await players.choose(second, accepting: { current }) }
        await gate.waitUntilStarted()
        current = false
        await gate.release()
        let accepted = await choosing.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(players.chosen, scenario.player.id)
        XCTAssertEqual(players.text, input)
        XCTAssertTrue(players.hasUnacceptedInput)
        XCTAssertFalse(players.busy)
        XCTAssertTrue(players.readIssues.isEmpty)
    }
}

private actor CatalogProfileGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var waiting = false
    func wait() async {
        waiting = true
        started?.resume()
        started = nil
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async {
        if waiting { return }
        await withCheckedContinuation { started = $0 }
    }
    func release() {
        continuation?.resume()
        continuation = nil
    }
}
