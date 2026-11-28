import Concurrency
import DataEditing
import Diagnostics
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerReadFailureTests: XCTestCase {
    func testCatalogueFailureReachesIssuesAndRetryKeepsTheExactProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let attempts = Mutex(0)
        let issues = ReadIssues()
        let session = PlayerSession(
            issues: issues,
            load: { _ in
                let attempt = attempts.withLock { value in
                    value += 1
                    return value
                }
                if attempt == 1 { throw WorldError.invalid("Catalogue access denied") }
                return FileCatalog(items: [scenario.player])
            })
        session.world = scenario.world
        let failed = await session.reload()
        XCTAssertFalse(failed)
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.selected)
        XCTAssertEqual(session.status, "Catalogue access denied")
        XCTAssertEqual(issues.entries.count, 1)
        XCTAssertEqual(issues.entries.first?.code, "player.read")
        XCTAssertTrue(issues.entries.first?.text.contains(scenario.world.lastPathComponent) == true)
        XCTAssertTrue(issues.entries.first?.text.contains("Catalogue access denied") == true)
        let recovered = await session.reload()
        XCTAssertTrue(recovered)
        XCTAssertEqual(session.selected?.player, scenario.player.player)
        XCTAssertEqual(session.readIssues.count, 0)
        XCTAssertEqual(issues.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testCancelledCatalogueReadDoesNotPublishALateIOFailure() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let attempts = Mutex(0)
        let started = expectation(description: "Catalogue reload started")
        let gate = HeldRead(started: started)
        let issues = ReadIssues()
        let session = PlayerSession(
            issues: issues,
            load: { _ in
                if attempts.withLock({ value in
                    value += 1
                    return value
                }) > 1 {
                    try await gate.wait()
                }
                return FileCatalog(items: [scenario.player])
            })
        session.world = scenario.world
        await session.reload()
        let status = session.status
        let pending = Task { await session.reload() }
        await fulfillment(of: [started], timeout: 5)
        pending.cancel()
        await gate.finish(.failure(WorldError.invalid("Late catalogue IO failure")))
        let accepted = await pending.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(session.status, status)
        XCTAssertEqual(session.selected?.player, scenario.player.player)
        XCTAssertFalse(session.busy)
        XCTAssertTrue(issues.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testAStaleCatalogueFailureCannotReachTheNextWorldOrIssues() async throws {
        let first = try PlayerSaveScenario(nested: false)
        let second = try PlayerSaveScenario(nested: true)
        defer {
            first.remove()
            second.remove()
        }
        let started = expectation(description: "Old catalogue read started")
        let gate = HeldRead(started: started)
        let issues = ReadIssues()
        let session = PlayerSession(
            issues: issues,
            load: { world in
                if world == first.world {
                    try await gate.wait()
                    return FileCatalog(items: [first.player])
                }
                return FileCatalog(items: [second.player])
            })
        session.world = first.world
        let pending = Task { await session.reload() }
        await fulfillment(of: [started], timeout: 5)
        session.reset()
        session.world = second.world
        await session.reload()
        let status = session.status
        await gate.finish(.failure(WorldError.invalid("Old catalogue IO failure")))
        let accepted = await pending.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(session.status, status)
        XCTAssertEqual(session.selected?.file, second.file)
        XCTAssertFalse(session.busy)
        XCTAssertTrue(issues.entries.isEmpty)
    }

    func testCurrentProfileReadFailureKeepsThePreviousProfileAndReportsItsFile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let started = expectation(description: "Profile read started")
        let gate = HeldRead(started: started)
        let issues = ReadIssues()
        let prepared = try await makeSession(scenario, issues: issues, gate: gate)
        let session = prepared.session
        let pending = Task { await session.choose(prepared.otherID) }
        await fulfillment(of: [started], timeout: 5)
        await gate.finish(.failure(WorldError.invalid("Profile access denied")))
        let accepted = await pending.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(session.chosen, scenario.player.id)
        XCTAssertEqual(session.selected?.player, scenario.player.player)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.readIssues.count, 1)
        XCTAssertEqual(session.readIssues.first?.file.lastPathComponent, prepared.otherID + ".dat")
        XCTAssertEqual(issues.entries.first?.code, "player.read")
        XCTAssertTrue(session.status.contains("Profile access denied"))
        XCTAssertTrue(issues.entries.first?.text.contains(prepared.otherID + ".dat") == true)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testCancelledProfileReadsRestoreThePreviousStatusForLateErrorsAndSuccess() async throws {
        for outcome in 0..<3 {
            let scenario = try PlayerSaveScenario(nested: false, rich: true)
            defer { scenario.remove() }
            let started = expectation(description: "Profile read started")
            let gate = HeldRead(started: started)
            let issues = ReadIssues()
            let prepared = try await makeSession(scenario, issues: issues, gate: gate)
            let session = prepared.session
            let previous = session.status
            let pending = Task { await session.choose(prepared.otherID) }
            await fulfillment(of: [started], timeout: 5)
            XCTAssertTrue(session.status.hasPrefix("Reading "))
            if outcome != 1 { pending.cancel() }
            switch outcome {
            case 0: await gate.finish(.failure(WorldError.invalid("Late profile IO failure")))
            case 1: await gate.finish(.failure(CancellationError()))
            default: await gate.finish(.success(()))
            }
            let accepted = await pending.value
            XCTAssertFalse(accepted)
            XCTAssertEqual(session.status, previous)
            XCTAssertEqual(session.chosen, scenario.player.id)
            XCTAssertEqual(session.selected?.player, scenario.player.player)
            XCTAssertFalse(session.busy)
            XCTAssertTrue(session.readIssues.isEmpty)
            XCTAssertTrue(issues.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        }
    }

    func testChoosingACachedProfileEndsThePreviousReadAndRejectsItsLateFailure() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let started = expectation(description: "Profile read started")
        let gate = HeldRead(started: started)
        let issues = ReadIssues()
        let prepared = try await makeSession(scenario, issues: issues, gate: gate)
        let session = prepared.session
        let previous = session.status
        let pending = Task { await session.choose(prepared.otherID) }
        await fulfillment(of: [started], timeout: 5)
        let chosen = await session.choose(scenario.player.id)
        XCTAssertTrue(chosen)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.status, previous)
        await gate.finish(.failure(WorldError.invalid("Retired profile IO failure")))
        let accepted = await pending.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(session.status, previous)
        XCTAssertEqual(session.chosen, scenario.player.id)
        XCTAssertEqual(session.selected?.player, scenario.player.player)
        XCTAssertTrue(session.readIssues.isEmpty)
        XCTAssertTrue(issues.entries.isEmpty)
    }

    private func makeSession(_ scenario: PlayerSaveScenario, issues: ReadIssues, gate: HeldRead) async throws -> (session: PlayerSession, otherID: String) {
        let otherID = "22345678-1234-1234-1234-123456789abc"
        try scenario.original.write(to: scenario.file.deletingLastPathComponent().appendingPathComponent(otherID + ".dat"))
        let session = PlayerSession(
            issues: issues,
            readProfile: { reference in
                if reference.id == scenario.player.id { return scenario.player }
                try await gate.wait()
                return try PlayerStorage.load(reference)
            })
        session.world = scenario.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded)
        XCTAssertEqual(session.profiles.count, 2)
        XCTAssertEqual(session.chosen, scenario.player.id)
        return (session, otherID)
    }

    private actor HeldRead {
        let started: XCTestExpectation
        var continuation: CheckedContinuation<Void, Error>?
        init(started: XCTestExpectation) { self.started = started }
        func wait() async throws {
            try await withCheckedThrowingContinuation {
                continuation = $0
                started.fulfill()
            }
        }
        func finish(_ result: Result<Void, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    private final class ReadIssues: IssueSink {
        struct Entry {
            let text: String
            let code: String
        }
        let enabled = true
        var entries: [Entry] = []
        func report(_ text: String, code: String, operation: String?) { entries.append(Entry(text: text, code: code)) }
        func action(_ label: String, status: String, started: Double, details: @autoclosure () -> [String: String]) {}
        func loading(_ progress: LoadingProgress) {}
    }
}
