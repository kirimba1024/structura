import AppKit
import Concurrency
import DataEditing
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PendingInventorySaveTests: XCTestCase {
    func testPlayerSaveAndSaveAllWaitForRemovalAndPreserveTheRichProfile() async throws {
        for nested in [false, true] {
            for saveAll in [false, true] {
                let scenario = try PlayerSaveScenario(nested: nested, rich: true)
                defer { scenario.remove() }
                let players = PlayerSession()
                players.world = scenario.world
                await players.reload()
                await players.choose(scenario.player.id)
                let editor = try inventoryEditor(players, scenario: scenario)
                let (gate, holding) = await holdWorker()
                defer {
                    gate.signal()
                    editor.cancel()
                }
                removeSlot(editor, players: players, id: scenario.player.id)
                XCTAssertTrue(players.hasUnacceptedInput)
                XCTAssertEqual(players.dirtyCount, 0)
                XCTAssertFalse(editor.hasInputChanges)
                let began = expectation(description: "Player save requested")
                var finished = false
                let saving = Task {
                    began.fulfill()
                    if saveAll {
                        try await players.saveAll()
                    } else {
                        let saved = await players.save()
                        XCTAssertTrue(saved, players.status)
                    }
                    finished = true
                }
                await fulfillment(of: [began], timeout: 5)
                XCTAssertFalse(finished)
                XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
                gate.signal()
                try await holding.value
                try await saving.value

                let saved = try XCTUnwrap(PlayerStorage.list(scenario.world).first)
                XCTAssertEqual(saved.player, try withoutSlot(scenario.player.player))
                XCTAssertEqual(saved.root["CustomRoot"], scenario.player.root["CustomRoot"])
                XCTAssertEqual(players.chosen, scenario.player.id)
                XCTAssertFalse(players.hasUnsavedChanges)
                XCTAssertFalse(players.isSaving)
                XCTAssertEqual(players.savedFiles.map(\.file.path), [scenario.file.path])
            }
        }
    }

    func testSaveAndCloseRecognizesAndWaitsForPendingRemoval() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let prompted = expectation(description: "Close asks about pending inventory change")
        var prompts = 0
        let dialogs = WindowDialogs { _, completion in
            prompts += 1
            prompted.fulfill()
            completion(.alertFirstButtonReturn)
        }
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]), dialogs: dialogs)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        let editor = try inventoryEditor(session.players, scenario: scenario)
        let (gate, holding) = await holdWorker()
        defer {
            gate.signal()
            editor.cancel()
        }
        removeSlot(editor, players: session.players, id: scenario.player.id)
        XCTAssertTrue(session.exit.hasUnsavedChanges)
        var finished = false
        let closing = Task {
            let result = await session.confirmClose()
            finished = true
            return result
        }
        await fulfillment(of: [prompted], timeout: 5)
        XCTAssertFalse(finished)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        gate.signal()
        try await holding.value
        let closed = await closing.value
        XCTAssertTrue(closed)
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, try withoutSlot(scenario.player.player))
        XCTAssertFalse(session.players.hasUnsavedChanges)
        await session.shutdown()
    }

    private func inventoryEditor(_ players: PlayerSession, scenario: PlayerSaveScenario) throws -> InventorySlotSession {
        let stack = try XCTUnwrap(scenario.player.player["Inventory"]?.items.first { $0["Slot"] == .byte(3) })
        let editor = players.inventoryInput(for: scenario.player.id).editor(key: "Inventory", path: [], dataVersion: 3955)
        editor.choose(3, entries: [3: stack])
        return editor
    }

    private func removeSlot(_ editor: InventorySlotSession, players: PlayerSession, id: String) {
        let source = players.documentText(for: id)!
        editor.update(
            0, source: source, key: "Inventory", path: [], dataVersion: 3955, acceptance: "Save player to accept.",
            current: { players.documentText(for: id) ?? "" }, accept: { _ = players.replaceData(id, expected: source, text: $0) })
    }

    private func withoutSlot(_ player: NBT) throws -> NBT {
        guard case .compound(var fields) = player else { throw WorldError.invalid("Expected player compound") }
        let remaining = player["Inventory"]!.items.filter { $0["Slot"] != .byte(3) }
        fields["Inventory"] = .list(type: 10, remaining.sorted { $0["Slot"]!.integer! < $1["Slot"]!.integer! })
        return .compound(fields)
    }

    private func holdWorker() async -> (DispatchSemaphore, Task<Void, Error>) {
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Inventory worker held before save")
        let holding = Task {
            try await InventoryInputSession.worker.run {
                started.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        return (gate, holding)
    }
}
