import AppKit
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class PlayerCloseTests: XCTestCase {
    private final class CloseAnswer {
        var value = NSApplication.ModalResponse.alertThirdButtonReturn
        var presentations = 0
    }
    private func open(_ scenario: PlayerSaveScenario, dialogs: WindowDialogs = WindowDialogs()) async throws -> DocumentSession {
        let materials = try TestResources.java1211Materials()
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("drafts").path]), dialogs: dialogs)
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        return session
    }

    func testAppliedPlayerPoseParticipatesInCloseCancelAndSave() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let answer = CloseAnswer()
        let dialogs = WindowDialogs { _, completion in
            answer.presentations += 1
            completion(answer.value)
        }
        let session = try await open(scenario, dialogs: dialogs)
        let editing = try XCTUnwrap(session.editing)
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        session.entityTransform.activate(in: session)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position = SIMD3(20.125, 72.75, -9.375)
        session.entityTransform.update(pose, in: session)
        await session.entityTransform.waitUntilIdle()
        XCTAssertTrue(EditorCommand.cancel.enabled(in: session))
        XCTAssertFalse(EditorCommand.undo.enabled(in: session))
        XCTAssertFalse(editing.canNavigateHistory)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        let menu = ApplicationMenu(session: session)
        XCTAssertNotNil(menu.root.item(withTitle: "Edit")?.submenu?.item(withTitle: "Cancel preview"))
        await session.entityTransform.applyPlayer(in: session)
        XCTAssertTrue(session.exit.hasUnsavedChanges)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        let cancelled = await session.confirmClose()
        XCTAssertFalse(cancelled)
        XCTAssertEqual(answer.presentations, 1)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        answer.value = .alertFirstButtonReturn
        let lease = try SaveLease(document: scenario.world, isWorld: true)
        let failed = await session.confirmClose()
        XCTAssertFalse(failed)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        XCTAssertFalse(session.closing)
        lease.release()
        let saved = await session.confirmClose()
        XCTAssertTrue(saved)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.position, pose.position)
        await session.shutdown()
    }

    func testCancelCommandRestoresPlayerWithoutUndoingDocumentHistory() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await open(scenario)
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        session.entityTransform.activate(in: session)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x += 1
        session.entityTransform.update(pose, in: session)
        await session.entityTransform.waitUntilIdle()
        EditorCommand.cancel.perform(in: session)
        await session.waitForPlayerGeometry()
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 1)
        XCTAssertFalse(session.entityTransform.hasPlayerPreview)
        XCTAssertFalse(editing.playerPreview)
        XCTAssertTrue(editing.canNavigateHistory)
        XCTAssertEqual(session.scenePlayer.entity?.position, scenario.player.position)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        await session.shutdown()
    }

    func testViewportEnterAppliesThePlayerPreviewWithoutSavingTheProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await open(scenario)
        let editing = try XCTUnwrap(session.editing)
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        session.entityTransform.activate(in: session)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x += 1.25
        session.entityTransform.update(pose, in: session)
        await session.entityTransform.waitUntilIdle()
        let viewport = MetalViewport(session: session)
        session.startSelecting()
        session.input.active = true
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: ViewportKey.enter))
        viewport.keyDown(with: event)
        for _ in 0..<200 where session.entityTransform.hasPlayerPreview { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(session.entityTransform.hasPlayerPreview)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        XCTAssertEqual(try EntityTree.position(SNBT.decode(session.players.text).preservingEmptyListTypes(from: scenario.player.player)), pose.position)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testDontSaveDiscardsCurrentPlayerInputButNewInputRejectsTheOldAnswer() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let shown = expectation(description: "Player close confirmation")
        var reply: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, completion in
            reply = completion
            shown.fulfill()
        }
        let session = try await open(scenario, dialogs: dialogs)
        session.players.text = try SNBT.encode(scenario.updated)
        let closing = Task { await session.confirmClose() }
        await fulfillment(of: [shown], timeout: 5)
        session.players.text = session.players.text.replacingOccurrences(of: "42L", with: "43L")
        reply?(.alertSecondButtonReturn)
        let discarded = await closing.value
        XCTAssertFalse(discarded)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertTrue(session.players.hasUnacceptedInput)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        let revision = session.players.revision
        try session.players.discardChanges(expectedRevision: revision)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        await session.shutdown()
    }

    func testDontSaveDiscardsCurrentPlayerInputWithoutWritingTheProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let dialogs = WindowDialogs { _, completion in completion(.alertSecondButtonReturn) }
        let session = try await open(scenario, dialogs: dialogs)
        session.players.text = try SNBT.encode(scenario.updated)
        let discarded = await session.confirmClose()
        XCTAssertTrue(discarded)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try SNBT.decode(session.players.text), scenario.player.player)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testExitSaveIncludesTheLocalPlayerAndWorldEdits() async throws {
        let scenario = try PlayerSaveScenario(nested: true)
        defer { scenario.remove() }
        let session = try await open(scenario)
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        session.players.text = try SNBT.encode(scenario.updated)
        let terminated = expectation(description: "Saved profiles before quitting")
        session.exit.terminate = { terminated.fulfill() }
        session.exit.request()
        session.exit.saveFiles()
        await session.exit.waitForSaving()
        XCTAssertTrue(session.exit.confirmationShown)
        XCTAssertFalse(session.closing)
        XCTAssertTrue(session.exit.error.isEmpty, session.exit.error)
        session.exit.quit()
        await fulfillment(of: [terminated], timeout: 20)
        XCTAssertTrue(session.closing)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, scenario.updated)
        XCTAssertEqual(try AnvilReader(world: scenario.world).read(point.column)?.sections[0]?.state(1, 1, 1), .air)
        await session.shutdown()
    }
}
