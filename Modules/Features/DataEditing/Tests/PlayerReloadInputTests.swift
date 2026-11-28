import Concurrency
import DataEditing
import Formats
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerReloadInputTests: XCTestCase {
    func testAnAlreadyCancelledReloadKeepsInputAndDoesNotStartAnotherRead() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let reads = Mutex(0)
        let io = WorkPool(name: "Player reload preflight", count: 1)
        let players = PlayerSession(
            worker: io,
            load: { world in
                reads.withLock { $0 += 1 }
                return try await io.run { FileCatalog(items: try PlayerStorage.list(world)) }
            })
        players.world = scenario.world
        await players.reload()
        let edits = try await editFields(in: players, scenario: scenario)
        let previousReads = reads.withLock { $0 }
        let revision = players.revision
        let text = players.text
        let cancelled = Task { await players.reload() }
        cancelled.cancel()
        let reloaded = await cancelled.value
        XCTAssertFalse(reloaded)
        XCTAssertEqual(reads.withLock { $0 }, previousReads)
        XCTAssertEqual(players.revision, revision)
        XCTAssertEqual(players.text, text)
        XCTAssertTrue(players.hasPendingInput(for: scenario.player.id))
        XCTAssertTrue(players.inventoryInput(for: scenario.player.id) === edits.inventory)
        XCTAssertTrue(players.propertyInput(for: scenario.player.id) === edits.properties)
        XCTAssertEqual(edits.slot.countText, "5")
        XCTAssertTrue(edits.properties.hasChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        let saved = await players.save()
        XCTAssertTrue(saved, players.status)
        try verifyEdits(scenario)
    }

    func testBusyReloadKeepsTheNextInputWhileAnEarlierSaveFinishes() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let started = expectation(description: "Earlier player save accepted")
        let gate = HeldWrite(started: started)
        let io = WorkPool(name: "Held player reload preflight", count: 1)
        let players = PlayerSession(
            worker: io,
            write: { player, text in
                await gate.wait()
                return try await io.run { try PlayerStorage.save(player, SNBT.decode(text).preservingEmptyListTypes(from: player.player)) }
            })
        players.world = scenario.world
        await players.reload()
        players.text = try SNBT.encode(scenario.updated)
        let saving = Task { await players.save() }
        await fulfillment(of: [started], timeout: 5)
        do {
            XCTAssertTrue(players.busy)
            let edits = try await editFields(in: players, scenario: scenario)
            let revision = players.revision
            let text = players.text
            let reloaded = await players.reload()
            XCTAssertFalse(reloaded)
            XCTAssertTrue(players.busy)
            XCTAssertEqual(players.revision, revision)
            XCTAssertEqual(players.text, text)
            XCTAssertTrue(players.hasPendingInput(for: scenario.player.id))
            XCTAssertTrue(players.inventoryInput(for: scenario.player.id) === edits.inventory)
            XCTAssertTrue(players.propertyInput(for: scenario.player.id) === edits.properties)
            XCTAssertEqual(edits.slot.countText, "5")
            XCTAssertTrue(edits.properties.hasChanges)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            await gate.release()
            let saved = await saving.value
            XCTAssertTrue(saved, players.status)
            XCTAssertTrue(players.hasPendingInput(for: scenario.player.id))
            try scenario.verify()
            let nextSaved = await players.save()
            XCTAssertTrue(nextSaved, players.status)
            try verifyEdits(scenario)
        } catch {
            await gate.release()
            _ = await saving.value
            throw error
        }
    }

    func testRefreshDiscoversAnotherProfileAndRevertWaitsForAReadableSavedProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.reload()
        let id = scenario.player.id
        let acceptedText = players.text
        let edits = try await editFields(in: players, scenario: scenario)
        players.text = acceptedText + " "
        let currentText = players.text
        let second = "22345678-1234-1234-1234-123456789abc"
        let secondFile = scenario.file.deletingLastPathComponent().appendingPathComponent(second + ".dat")
        try scenario.original.write(to: secondFile)
        XCTAssertFalse(players.hasUnsavedChanges)

        let refreshed = await players.reload()
        XCTAssertTrue(refreshed, players.status)
        XCTAssertEqual(Set(players.profiles.map(\.id)), [id, second])
        XCTAssertEqual(players.chosen, id)
        XCTAssertEqual(players.text, currentText)
        XCTAssertTrue(players.inventoryInput(for: id) === edits.inventory)
        XCTAssertTrue(players.propertyInput(for: id) === edits.properties)
        XCTAssertEqual(edits.slot.countText, "5")
        XCTAssertTrue(edits.properties.hasChanges)

        try Data([0]).write(to: scenario.file)
        let failed = await players.refreshCatalog(revertingChanges: true)
        XCTAssertEqual(failed, Set<String>())
        XCTAssertTrue(players.readIssues.contains { $0.file.resolvingSymlinksInPath() == scenario.file.resolvingSymlinksInPath() })
        XCTAssertTrue(players.hasUnacceptedInput)
        XCTAssertEqual(players.text, currentText)
        XCTAssertEqual(edits.slot.countText, "5")
        XCTAssertTrue(edits.properties.hasChanges)

        try scenario.original.write(to: scenario.file)
        let reverted = await players.refreshCatalog(revertingChanges: true)
        XCTAssertEqual(reverted, [id])
        XCTAssertFalse(players.hasUnacceptedInput)
        XCTAssertEqual(players.text, acceptedText)
        XCTAssertFalse(edits.inventory.hasChanges)
        XCTAssertFalse(edits.properties.hasChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        XCTAssertEqual(try Data(contentsOf: secondFile), scenario.original)
    }

    private func editFields(in players: PlayerSession, scenario: PlayerSaveScenario) async throws -> (
        inventory: InventoryInputSession, slot: InventorySlotSession, properties: NBTPropertiesInputSession
    ) {
        let properties = players.propertyInput(for: scenario.player.id)
        await properties.refresh(players.text, player: true, dataVersion: 3955)
        let health = try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] })
        let inventory = players.inventoryInput(for: scenario.player.id)
        let slot = inventory.editor(key: "Inventory", path: [], dataVersion: 3955)
        let current = try SNBT.decode(players.text)
        let stack = try XCTUnwrap(current["Inventory"]?.items.first { $0["Slot"] == .byte(3) })
        slot.choose(3, entries: [3: stack])
        slot.countText = "5"
        properties.edit("9.25", property: health)
        XCTAssertTrue(inventory.hasChanges)
        XCTAssertTrue(properties.hasChanges)
        return (inventory, slot, properties)
    }

    private func verifyEdits(_ scenario: PlayerSaveScenario) throws {
        let stored = try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.id == scenario.player.id })
        XCTAssertEqual(stored.player["Health"], .float(9.25))
        XCTAssertEqual(stored.player["Inventory"]?.items.first { $0["Slot"] == .byte(3) }?["count"], .int(5))
        XCTAssertEqual(stored.player["Foreign"], scenario.player.player["Foreign"])
    }

    private actor HeldWrite {
        let started: XCTestExpectation
        var released = false
        var continuation: CheckedContinuation<Void, Never>?
        init(started: XCTestExpectation) { self.started = started }
        func wait() async {
            guard !released else { return }
            await withCheckedContinuation {
                continuation = $0
                started.fulfill()
            }
        }
        func release() {
            released = true
            continuation?.resume()
            continuation = nil
        }
    }
}
