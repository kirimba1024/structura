import DataEditing
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PlayerSupportWorkflowTests: XCTestCase {
    func testMoveAndInventoryRecoveryUseDraftHistoryThenSaveOnlyTheSelectedProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        let chosen = await session.players.choose(scenario.player.id)
        XCTAssertTrue(chosen)
        let before = session.players.text
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        let destination = AsyncTestCheckpoint(PlayerDestination(position: SIMD3(-20.125, 82.5, 9.25), dimension: "minecraft:the_nether"))
        let moved = await session.applyPlayerSupport(.move(destination.value), id: scenario.player.id)
        XCTAssertTrue(moved, session.players.status)
        XCTAssertEqual(try SNBT.decode(session.players.text)["Dimension"], .string(destination.value.dimension))
        XCTAssertNil(session.scenePlayer.displayed)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.players.text, before)
        XCTAssertEqual(session.scenePlayer.displayed?.dimension, "minecraft:overworld")
        editing.redo()
        await editing.waitForAction()
        XCTAssertNil(session.scenePlayer.displayed)
        let afterMove = session.players.text
        session.players.text = try SNBT.encode(scenario.updated)
        let restored = await session.applyPlayerSupport(.restoreInventory(scenario.file, enderChest: false), id: scenario.player.id)
        XCTAssertTrue(restored, session.players.status)
        XCTAssertEqual(
            try SNBT.decode(session.players.text).preservingEmptyListTypes(from: scenario.player.player)["Inventory"], scenario.player.player["Inventory"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: scenario.player.player)["Inventory"], scenario.updated["Inventory"])
        session.players.text = afterMove
        let saved = await session.players.save()
        XCTAssertTrue(saved, session.players.status)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.dimension, destination.value.dimension)
        await session.shutdown()
    }

    func testLateSupportActionCannotReplaceANewerDraft() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.loadIfNeeded()
        let gate = expectation(description: "Worker held")
        let release = DispatchSemaphore(value: 0)
        let held = Task {
            try await players.worker.run {
                gate.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [gate], timeout: 5)
        let started = expectation(description: "Support action started")
        let action = Task {
            started.fulfill()
            return try await players.applySupport(.move(.init(position: SIMD3(1, 80, 2), dimension: "minecraft:overworld")), for: scenario.player.id)
        }
        await fulfillment(of: [started], timeout: 5)
        players.text = try SNBT.encode(scenario.updated)
        release.signal()
        _ = try await held.value
        do {
            _ = try await action.value
            XCTFail("Accepted an outdated player action")
        } catch {}
        XCTAssertEqual(try SNBT.decode(players.text)["Inventory"], scenario.updated["Inventory"])
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testRecoveryKeepsDifferentEmptyListTypesThroughUndoRedoAndSave() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        await session.players.loadIfNeeded()
        let path = NBTPath(components: [.key("Inventory"), .index(1), .key("components"), .key("mod:foreign"), .key("empty")])
        let root = try path.replacing(in: scenario.player.root, with: .list(type: 2, []))
        let backup = scenario.file.deletingLastPathComponent().appendingPathComponent(scenario.file.lastPathComponent + "_old")
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: backup)
        let restored = await session.applyPlayerSupport(.restoreInventory(backup, enderChest: false), id: scenario.player.id)
        XCTAssertTrue(restored, session.players.status)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        XCTAssertEqual(path.value(in: try XCTUnwrap(session.players.selected).player), .list(type: 2, []))
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(path.value(in: try XCTUnwrap(session.players.selected).player), .list(type: 4, []))
        editing.redo()
        await editing.waitForAction()
        XCTAssertTrue(session.players.hasUnsavedChanges)
        let saved = await session.players.save()
        XCTAssertTrue(saved, session.players.status)
        XCTAssertEqual(path.value(in: try XCTUnwrap(PlayerStorage.list(scenario.world).first).player), .list(type: 2, []))
        XCTAssertEqual(try Data(contentsOf: backup), try Deflater.encode(NBTWriter.encode(root), gzip: true))
        await session.shutdown()
    }

    func testGoToDeathMovesTheCameraAndKeepsTheProfileDraft() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        await session.players.loadIfNeeded()
        guard case .compound(var fields) = scenario.player.player else { return XCTFail("Player compound") }
        fields["LastDeathLocation"] = .compound(["pos": .ints([-14, 65, 9]), "dimension": .string("minecraft:overworld")])
        session.players.text = try SNBT.encode(.compound(fields))
        let draft = session.players.text
        let previous = session.camera.position
        session.openPlayerDataEditor()
        await session.goToLastDeath(id: scenario.player.id)
        try verifyDeathNavigation(session,scenario: scenario,previous: previous,draft: draft)
        await session.shutdown()
    }

    private func verifyDeathNavigation(_ session: DocumentSession,scenario: PlayerSaveScenario,previous: SIMD3<Double>,draft: String) throws {
        XCTAssertTrue(session.showsScene)
        XCTAssertNotEqual(session.camera.position, previous)
        let toward = SIMD3<Double>(session.camera.forward) * 8
        let target = session.camera.position + toward
        XCTAssertEqual(target.x, -14, accuracy: 0.001)
        XCTAssertEqual(target.y, 65.9, accuracy: 0.001)
        XCTAssertEqual(target.z, 9, accuracy: 0.001)
        XCTAssertEqual(session.players.text, draft)
        let bytes = try Data(contentsOf: scenario.file)
        XCTAssertEqual(bytes, scenario.original)
    }

    func testGoToDeathOpensTheSavedDimensionWithoutChangingTheProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let nether = scenario.world.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: nether, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: scenario.world.appendingPathComponent("region"), to: nether.appendingPathComponent("region"))
        guard case .compound(var fields) = scenario.player.root else { return XCTFail("Player compound") }
        fields["LastDeathLocation"] = .compound(["pos": .ints([-14, 65, 9]), "dimension": .string("minecraft:the_nether")])
        let original = try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true)
        try original.write(to: scenario.file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        await session.players.loadIfNeeded()
        await session.goToLastDeath(id: scenario.player.id)
        XCTAssertEqual(session.dimensionID, "minecraft:the_nether", session.details)
        XCTAssertTrue(session.showsScene)
        let target = session.camera.position + SIMD3<Double>(session.camera.forward) * 8
        XCTAssertEqual(target.x, -14, accuracy: 0.001)
        XCTAssertEqual(target.y, 65.9, accuracy: 0.001)
        XCTAssertEqual(target.z, 9, accuracy: 0.001)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), original)
        await session.shutdown()
    }

    func testReopeningTheSameWorldRejectsAnOldSupportResult() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.loadIfNeeded()
        let held = expectation(description: "Worker held")
        let started = expectation(description: "Support started")
        let release = DispatchSemaphore(value: 0)
        let blocker = Task {
            try await players.worker.run {
                held.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [held], timeout: 5)
        let action = Task {
            started.fulfill()
            return try await players.applySupport(.move(.init(position: SIMD3(1, 80, 2), dimension: "minecraft:the_nether")), for: scenario.player.id)
        }
        await fulfillment(of: [started], timeout: 5)
        players.world = scenario.world
        release.signal()
        _ = try await blocker.value
        do {
            _ = try await action.value
            XCTFail("Accepted an old world action")
        } catch { XCTAssertTrue(error is CancellationError) }
        await players.loadIfNeeded()
        XCTAssertEqual(players.selected?.player, scenario.player.player)
        XCTAssertFalse(players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }
}
