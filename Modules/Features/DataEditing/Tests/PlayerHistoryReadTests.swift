import Concurrency
import DataEditing
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerHistoryReadTests: XCTestCase {
    func testAnEvictedProfileIsReadWithoutChangingSelectionOrTheCleanCache() async throws {
        let (session, player) = try await makeSession()
        let state = session.historyState
        let revision = session.revision
        let chosen = session.chosen
        let chosenText = session.text
        XCTAssertEqual(session.players.count, 16)
        XCTAssertNil(session.documentData(for: player.id))
        let raw = "  " + (try SNBT.encode(player.player)) + "  "
        let reading = try await session.historyDocument(for: player.id, matching: raw, value: player.player)
        let draft = try XCTUnwrap(reading)
        XCTAssertEqual(draft.text, raw)
        XCTAssertEqual(draft.baseline, raw)
        XCTAssertEqual(draft.typeSource, player.player)
        XCTAssertEqual(draft.source.digest, player.digest)
        XCTAssertEqual(session.historyState, state)
        XCTAssertEqual(session.revision, revision)
        let updated = try NBTPath("Foreign").replacing(in: player.player, with: .long(9_007_199_254_740_994))
        let text = try SNBT.encode(updated)
        XCTAssertTrue(session.replaceHistoryDocument(draft, text: text, typeSource: updated))
        XCTAssertEqual(session.chosen, chosen)
        XCTAssertEqual(session.text, chosenText)
        XCTAssertEqual(session.players.count, 17)
        XCTAssertEqual(session.dirtyCount, 1)
        XCTAssertEqual(session.documentData(for: player.id)?.player, updated)
        XCTAssertEqual(session.documentData(for: player.id)?.player["Empty"], .list(type: 4, []))
        session.world = nil
    }

    func testLateSuccessAndFailureCannotCrossNewInputReopeningOrCancellation() async throws {
        for failure in [false, true] {
            for interruption in ["input", "scope", "cancel"] {
                let pool = WorkPool(name: "Player history read", count: 1)
                let (session, player) = try await makeSession(worker: pool, failing: failure)
                let occupied = expectation(description: "History read worker held")
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let held = Task {
                    try await pool.run {
                        occupied.fulfill()
                        release.wait()
                    }
                }
                await fulfillment(of: [occupied], timeout: 5)
                let reading = Task { try await session.historyDocument(for: player.id, matching: "expected", value: player.player) }
                try await waitForQueuedWork(pool, 2)
                if interruption == "scope" { session.world = player.world }
                if interruption == "input" { session.text += " " }
                if interruption == "cancel" { reading.cancel() }
                let state = session.historyState
                let revision = session.revision
                release.signal()
                _ = try await held.value
                do {
                    _ = try await reading.value
                    XCTFail("Accepted a stale history read")
                } catch { XCTAssertTrue(error is CancellationError, error.localizedDescription) }
                XCTAssertEqual(session.historyState, state)
                XCTAssertEqual(session.revision, revision)
                XCTAssertNil(session.documentData(for: player.id))
                session.world = nil
            }
        }
    }

    private func makeSession(worker: WorkPool = WorkPool(name: "Player history fixture", count: 1), failing: Bool = false) async throws -> (
        PlayerSession, PlayerData
    ) {
        let world = URL(fileURLWithPath: "/in-memory-players/" + UUID().uuidString)
        let root: NBT = .compound([
            "Pos": .list(type: 6, [.double(1), .double(70), .double(2)]), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        let values = (0..<18).map { index in
            PlayerData(
                id: "p\(index)", name: "Player \(index)", file: world.appendingPathComponent("p\(index).dat"), world: world,
                nested: false, root: root, player: root, digest: Data([UInt8(index)]), dataVersion: 3955)
        }
        let session = PlayerSession(
            worker: worker, load: { _ in FileCatalog(items: values) },
            readProfile: { profile in
                try await worker.run {
                    if failing, profile.id == values[0].id { throw WorldError.invalid("Delayed history read failure") }
                    return values.first { $0.id == profile.id }!
                }
            })
        session.world = world
        await session.loadIfNeeded()
        for player in values.dropFirst() {
            let chosen = await session.choose(player.id)
            XCTAssertTrue(chosen)
        }
        return (session, values[0])
    }
}
