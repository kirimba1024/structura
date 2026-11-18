import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerSupportSnapshotTests: XCTestCase {
    func testStoredInformationSourceDoesNotFollowRawOrTypedPlayerPreviewInput() async throws {
        let (session, id) = try await playerSession()
        let original = try XCTUnwrap(session.storedProfile(for: id))
        let text = "{Pos:[99d,80d,9d],Health:3f,Foreign:99L}"
        let typed = try SNBT.decode(text)
        XCTAssertTrue(session.replaceDraft(id, expected: session.text, text: text, typeSource: typed))
        XCTAssertNotEqual(session.selected?.player, original.player)
        XCTAssertEqual(session.storedProfile(for: id)?.player, original.player)
        session.world = nil
        XCTAssertNil(session.storedProfile(for: id))
    }

    func testSummaryUsesTheCurrentDraftAndPreservesTypedInput() async throws {
        let (session, id) = try await playerSession()
        session.text =
            "{Pos:[12.5d,70d,-9d],Dimension:'minecraft:the_nether',LastDeathLocation:{pos:[I;3,65,-7],dimension:'minecraft:overworld'},Foreign:9007199254740993L}"
        let text = session.text
        let snapshot = try await session.supportSnapshot(session.supportRequest(for: id))
        XCTAssertEqual(snapshot.position, SIMD3(12.5, 70, -9))
        XCTAssertEqual(snapshot.dimension, "minecraft:the_nether")
        XCTAssertEqual(snapshot.death, PlayerDestination(position: SIMD3(3, 65, -7), dimension: "minecraft:overworld"))
        XCTAssertNil(snapshot.deathIssue)
        XCTAssertEqual(session.text, text)
    }

    func testUnknownDeathFormatRetainsPositionAndExplainsItsUnavailableAction() async throws {
        let (session, id) = try await playerSession()
        session.text = "{Pos:[1d,64d,2d],Dimension:'minecraft:overworld',LastDeathLocation:{pos:[1,2,3],dimension:'minecraft:overworld'}}"
        let snapshot = try await session.supportSnapshot(session.supportRequest(for: id))
        XCTAssertEqual(snapshot.position, SIMD3(1, 64, 2))
        XCTAssertNil(snapshot.death)
        XCTAssertTrue(snapshot.deathIssue?.contains("unfamiliar format") == true)
    }

    func testQueuedResultsAndErrorsCannotSurviveChangedInputOrDocumentScope() async throws {
        for invalidInput in [false, true] {
            for changeDocument in [false, true] {
                let pool = WorkPool(name: "Held player support parse", count: 1)
                let (session, id) = try await playerSession(worker: pool)
                let valid = session.text
                if invalidInput { session.text = "{broken" }
                let request = session.supportRequest(for: id)
                let occupied = expectation(description: "Support worker held")
                let started = expectation(description: "Support read requested")
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let blocking = Task {
                    try await pool.run {
                        occupied.fulfill()
                        release.wait()
                    }
                }
                await fulfillment(of: [occupied], timeout: 2)
                let reading = Task {
                    started.fulfill()
                    return try await session.supportSnapshot(request)
                }
                await fulfillment(of: [started], timeout: 2)
                if changeDocument { session.world = nil } else { session.text = invalidInput ? valid : valid + " " }
                release.signal()
                do {
                    _ = try await reading.value
                    XCTFail("Published an old player's support read")
                } catch { XCTAssertTrue(error is CancellationError) }
                _ = try await blocking.value
            }
        }
    }

    private func playerSession(worker: WorkPool = WorkPool(name: "Player support snapshot", count: 1)) async throws -> (PlayerSession, String) {
        let world = URL(fileURLWithPath: "/player-support-snapshot/" + UUID().uuidString)
        let data = try SNBT.decode("{Pos:[1d,64d,2d],Dimension:'minecraft:overworld'}")
        let player = PlayerData(
            id: "player", name: "Player", file: world.appendingPathComponent("player.dat"), world: world, nested: false,
            root: data, player: data, digest: Data([1]), dataVersion: 3955)
        let session = PlayerSession(worker: worker, load: { _ in FileCatalog(items: [player]) })
        session.world = world
        await session.reload()
        let selected = await session.choose(player.id)
        XCTAssertTrue(selected)
        return (session, player.id)
    }
}
