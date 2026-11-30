import Assets
import DataEditing
import Editing
import Formats
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CommandAcknowledgementTests: XCTestCase {
    private func preparedMaterials() async throws -> MaterialLibrary {
        try await Task.detached { try TestResources.materials() }.value
    }

    private func open(_ fixture: EditorFeedbackFixture) async throws {
        fixture.session.open(fixture.file, preparedMaterials: try await preparedMaterials())
        await fixture.session.waitForOpening()
    }

    func testApplyAcknowledgesBeforeItsTaskCanRun() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.propose(erase: false)
        EditorCommand.apply.perform(in: fixture.session)
        XCTAssertTrue(editing.busy)
        XCTAssertFalse(editing.statusModel.message.isEmpty)
        await editing.waitForAction()
        await fixture.session.shutdown()
    }

    func testUndoAcknowledgesWithItsReasonBeforeHistoryRuns() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.propose(erase: false)
        editing.apply()
        await editing.waitForAction()
        EditorCommand.undo.perform(in: fixture.session)
        XCTAssertTrue(editing.busy)
        XCTAssertTrue(editing.statusModel.message.localizedCaseInsensitiveContains("Undo"))
        await editing.waitForAction()
        await fixture.session.shutdown()
    }

    func testSaveAcknowledgesBeforeFileWorkRuns() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        XCTAssertNotNil(EditorCommand.save.disabledReason(in: fixture.session))
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.propose(erase: false)
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(EditorCommand.save.disabledReason(in: fixture.session))
        EditorCommand.save.perform(in: fixture.session)
        XCTAssertTrue(editing.fileBusy)
        XCTAssertTrue(editing.statusModel.fileMessage.contains("Saving"))
        await editing.waitForAcceptedWrites()
        await fixture.session.shutdown()
    }

    func testFillShowsItsProposalInTheCallingTurn() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.propose(erase: false)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("Apply"))
        editing.cancel()
        await fixture.session.shutdown()
    }

    func testMoveAcknowledgesPreparationBeforeReadingSelection() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.blockTransform.move(.init(x: 3, y: 1, z: 3), in: editing)
        XCTAssertTrue(editing.blockTransform.isRunning)
        XCTAssertTrue(editing.statusModel.message.localizedCaseInsensitiveContains("Preparing"))
        await editing.blockTransform.waitUntilIdle()
        editing.cancel()
        await fixture.session.shutdown()
    }

    func testOpenAcknowledgesWithRealProgressBeforeReadingSource() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        fixture.session.open(fixture.file, preparedMaterials: try await preparedMaterials())
        XCTAssertNotNil(fixture.session.openingStage)
        XCTAssertNotNil(fixture.session.loading)
        XCTAssertNil(fixture.session.loading?.snapshot.outcome)
        await fixture.session.waitForOpening()
        await fixture.session.shutdown()
    }

    func testFindAcknowledgesBeforeScanningColumns() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.search.text = "chest"
        editing.search.find(selection: nil, cells: nil, center: .zero)
        XCTAssertTrue(editing.search.running)
        XCTAssertEqual(editing.search.status, "Searching · All objects · “chest”")
        await editing.search.waitUntilIdle()
        await fixture.session.shutdown()
    }

    func testInspectAcknowledgesBeforeDecodingData() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.inspectBlock()
        XCTAssertTrue(editing.preparing)
        XCTAssertTrue(editing.statusModel.message.contains("Inspect"))
        await editing.waitForAction()
        await fixture.session.shutdown()
    }

    func testSavePlayerAcknowledgesBeforeItsTaskCanRun() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        session.players.text = try SNBT.encode(scenario.updated)
        let task = try XCTUnwrap(session.requestPlayerSaveData())
        XCTAssertTrue(session.players.status.contains("Preparing player save"))
        await task.value
        await session.shutdown()
    }

    func testEscapeRemovesTheGhostInTheCallingTurn() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 8, 8))
        defer { fixture.remove() }
        try await open(fixture)
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        editing.propose(erase: true)
        XCTAssertNotNil(editing.preview)
        fixture.session.escapeWorkspace()
        XCTAssertNil(editing.preview)
        await fixture.session.shutdown()
    }

    func testQueuedPlayerSaveCannotFollowAnotherProfileOrAReopenedScope() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let otherID = "22345678-1234-1234-1234-123456789abc"
        let other = scenario.file.deletingLastPathComponent().appendingPathComponent(otherID + ".dat")
        try scenario.original.write(to: other)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        await session.players.choose(otherID)
        await session.players.choose(scenario.player.id)
        session.players.text = try SNBT.encode(scenario.updated)
        let queued = try XCTUnwrap(session.requestPlayerSaveData())
        await session.players.choose(otherID)
        await queued.value
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        XCTAssertEqual(try Data(contentsOf: other), scenario.original)
        await session.players.choose(scenario.player.id)
        XCTAssertFalse(session.players.hasUnacceptedInput)
        XCTAssertNotNil(session.players.saveRestriction(for: session.players.selected))
        session.players.text = try SNBT.encode(scenario.updated)
        let previousScope = session.players.scopeID
        let reopened = try XCTUnwrap(session.requestPlayerSaveData())
        session.players.reset()
        session.players.world = scenario.world
        await session.players.reload()
        await reopened.value
        XCTAssertNotEqual(session.players.scopeID, previousScope)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }
}
