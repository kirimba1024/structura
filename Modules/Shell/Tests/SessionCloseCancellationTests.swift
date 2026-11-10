import AppKit
import DataEditing
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SessionCloseCancellationTests: XCTestCase {
    func testCancelledPlayerSaveKeepsTheDocumentOpenWithoutAnErrorIssueOrErrorSheet() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let players = PlayerSession(load: { _ in FileCatalog(items: [scenario.player]) }, write: { _, _ in throw CancellationError() })
        var presentations = 0
        let dialogs = WindowDialogs { _, completion in
            presentations += 1
            completion(.alertFirstButtonReturn)
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: dialogs, players: players)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        await players.reload()
        await players.choose(scenario.player.id)
        players.text = try SNBT.encode(scenario.updated)
        let issues = session.issues.issues.map(\.text)
        let closed = await session.confirmClose()
        XCTAssertFalse(closed)
        XCTAssertFalse(session.closing)
        XCTAssertTrue(players.hasUnsavedChanges)
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(session.issues.issues.map(\.text), issues)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }
}
