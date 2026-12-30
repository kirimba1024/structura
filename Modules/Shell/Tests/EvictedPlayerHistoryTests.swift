import DataEditing
import Document
import Editing
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EvictedPlayerHistoryTests: XCTestCase {
    func testSavedMoveKeepsUndoRedoAndEarlierWorldWorkAfterEviction() async throws {
        for nested in [false, true] {
            let fixture = try await Fixture(nested: nested)
            defer { fixture.scenario.remove() }
            try await fixture.fill()
            let before = try XCTUnwrap(fixture.players.selected).player
            try await fixture.move(fixture.scenario.player.id)
            let moved = try XCTUnwrap(fixture.players.selected).player
            let saved = try Data(contentsOf: fixture.scenario.file)
            try await fixture.evict()
            let chosen = fixture.players.chosen
            let text = fixture.players.text
            fixture.editing.undo()
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.cursor, 1, fixture.editing.statusModel.message)
            XCTAssertEqual(fixture.players.documentData(for: fixture.scenario.player.id)?.player, before)
            XCTAssertEqual(fixture.players.chosen, chosen)
            XCTAssertEqual(fixture.players.text, text)
            fixture.editing.undo()
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.cursor, 0)
            let restoredBlock = try await fixture.block()
            XCTAssertEqual(restoredBlock, "minecraft:stone")
            fixture.editing.redo()
            await fixture.editing.waitForAction()
            fixture.editing.redo()
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.cursor, 2, fixture.editing.statusModel.message)
            XCTAssertEqual(fixture.players.documentData(for: fixture.scenario.player.id)?.player, moved)
            XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), saved)
            await fixture.session.shutdown()
        }
    }

    func testSelectiveInventoryInverseKeepsTheOtherDraftAndCanSaveUsingTheReloadedBaseline() async throws {
        for nested in [false, true] {
            let fixture = try await Fixture(nested: nested)
            defer { fixture.scenario.remove() }
            let before = try XCTUnwrap(fixture.players.selected).player
            let inventory = try InventoryEditing.items(fixture.scenario.updated, key: "Inventory")
            let index = try XCTUnwrap(inventory.firstIndex { $0["Slot"]?.integer == 103 })
            let path = NBTPath(components: [.key("Inventory"), .index(index), .key("components"), .key("mod:foreign"), .key("empty")])
            let restored = try path.replacing(in: fixture.scenario.updated, with: .list(type: 2, []))
            let backup = URL(fileURLWithPath: fixture.scenario.file.path + "_old")
            let root = nested ? try NBTPath("Data.Player").replacing(in: fixture.scenario.player.root, with: restored) : restored
            let backupBytes = try Deflater.encode(NBTWriter.encode(root), gzip: true)
            try backupBytes.write(to: backup)
            let accepted = await fixture.session.applyPlayerSupport(.restoreInventory(backup, enderChest: false), id: fixture.scenario.player.id)
            XCTAssertTrue(accepted, fixture.players.status)
            let after = try XCTUnwrap(fixture.players.selected).player
            XCTAssertEqual(inventoryEmpty(after), .list(type: 2, []))
            let entry = try XCTUnwrap(fixture.editing.editHistory.presentation.entries.last)
            let saveAccepted = await fixture.players.save()
            XCTAssertTrue(saveAccepted)
            let saved = try Data(contentsOf: fixture.scenario.file)
            try await fixture.fill()
            try await fixture.evict()
            fixture.players.text += " "
            let chosen = fixture.players.chosen
            let otherText = fixture.players.text
            fixture.editing.undoOnlyHistory(entry)
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.cursor, 3, fixture.editing.statusModel.message)
            XCTAssertEqual(fixture.players.documentData(for: fixture.scenario.player.id)?.player, before)
            XCTAssertEqual(fixture.players.chosen, chosen)
            XCTAssertEqual(fixture.players.text, otherText)
            let unchangedBlock = try await fixture.block()
            XCTAssertEqual(unchangedBlock, "minecraft:glass")
            XCTAssertEqual(try Data(contentsOf: fixture.scenario.file), saved)
            fixture.editing.undo()
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.players.documentData(for: fixture.scenario.player.id)?.player, after)
            fixture.editing.redo()
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.players.documentData(for: fixture.scenario.player.id)?.player, before)
            let inverseSaved = await fixture.players.save(fixture.scenario.player.id)
            XCTAssertTrue(inverseSaved, fixture.players.status)
            let reloaded = try PlayerStorage.load(PlayerReference(fixture.scenario.player))
            XCTAssertEqual(reloaded.player, before)
            XCTAssertEqual(inventoryEmpty(reloaded.player), .list(type: 4, []))
            XCTAssertEqual(try Data(contentsOf: backup), backupBytes)
            XCTAssertEqual(fixture.players.chosen, chosen)
            XCTAssertEqual(fixture.players.text, otherText)
            await fixture.session.shutdown()
        }
    }

    func testRestoreCrossesMoreSavedProfilesThanTheCleanCacheCanHold() async throws {
        let fixture = try await Fixture(nested: false)
        defer { fixture.scenario.remove() }
        try await fixture.fill()
        let ids = [fixture.scenario.player.id] + Array(fixture.others.prefix(16))
        var before: [String: NBT] = [:]
        var after: [String: NBT] = [:]
        for (index, id) in ids.enumerated() {
            let chosen = await fixture.players.choose(id)
            XCTAssertTrue(chosen)
            before[id] = fixture.players.selected?.player
            try await fixture.move(id, offset: index)
            after[id] = fixture.players.selected?.player
        }
        try await fixture.evict()
        let chosen = fixture.players.chosen
        fixture.editing.restoreHistory(to: 0)
        await fixture.editing.waitForAction()
        XCTAssertEqual(fixture.editing.editHistory.cursor, 0, fixture.editing.statusModel.message)
        let restoredBlock = try await fixture.block()
        XCTAssertEqual(restoredBlock, "minecraft:stone")
        for id in ids { XCTAssertEqual(fixture.players.documentData(for: id)?.player, before[id]) }
        XCTAssertEqual(fixture.players.chosen, chosen)
        fixture.editing.restoreHistory(to: ids.count + 1)
        await fixture.editing.waitForAction()
        XCTAssertEqual(fixture.editing.editHistory.cursor, ids.count + 1, fixture.editing.statusModel.message)
        let redoneBlock = try await fixture.block()
        XCTAssertEqual(redoneBlock, "minecraft:glass")
        for id in ids { XCTAssertEqual(fixture.players.documentData(for: id)?.player, after[id]) }
        XCTAssertEqual(fixture.players.chosen, chosen)
        await fixture.session.shutdown()
    }

    func testExternalTypedChangeMissingFileAndReadFailureLeaveOtherHistoryUntouched() async throws {
        for failure in ["typed", "missing", "unreadable"] {
            let fixture = try await Fixture(nested: false)
            defer { fixture.scenario.remove() }
            try await fixture.fill()
            try await fixture.move(fixture.scenario.player.id)
            try await fixture.evict()
            if failure == "missing" {
                try FileManager.default.removeItem(at: fixture.scenario.file)
            } else if failure == "unreadable" {
                try Data([1, 2, 3]).write(to: fixture.scenario.file)
            } else {
                var reader = NBTReader(try Inflater.decode(Data(contentsOf: fixture.scenario.file)))
                let root = try NBTPath("Foreign.empty").replacing(in: reader.read(), with: .list(type: 2, []))
                try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: fixture.scenario.file)
            }
            let bytes = try? Data(contentsOf: fixture.scenario.file)
            let history = fixture.editing.editHistory.presentation
            let chosen = fixture.players.chosen
            let text = fixture.players.text
            fixture.editing.restoreHistory(to: 0)
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.presentation, history)
            let unchangedBlock = try await fixture.block()
            XCTAssertEqual(unchangedBlock, "minecraft:glass")
            XCTAssertNil(fixture.players.documentData(for: fixture.scenario.player.id))
            XCTAssertEqual(fixture.players.chosen, chosen)
            XCTAssertEqual(fixture.players.text, text)
            XCTAssertEqual(try? Data(contentsOf: fixture.scenario.file), bytes)
            XCTAssertTrue(
                fixture.session.issues.issues.contains { $0.text.contains(failure == "typed" ? "player data changed" : "Unable to read player history") })
            await fixture.session.shutdown()
        }
    }

    func testRawTypedAndPendingInventoryInputStillRefuseHistory() async throws {
        for input in ["raw", "typed", "inventory"] {
            let fixture = try await Fixture(nested: false)
            defer { fixture.scenario.remove() }
            try await fixture.fill()
            try await fixture.move(fixture.scenario.player.id)
            try await fixture.evict()
            let chosen = await fixture.players.choose(fixture.scenario.player.id)
            XCTAssertTrue(chosen)
            if input == "raw" {
                fixture.players.text += " "
            } else if input == "typed" {
                let value = try NBTPath("Foreign.empty").replacing(in: XCTUnwrap(fixture.players.selected).player, with: .list(type: 2, []))
                XCTAssertTrue(
                    fixture.players.replaceData(fixture.scenario.player.id, expected: fixture.players.text, text: fixture.players.text, typeSource: value))
            } else {
                let editor = fixture.players.inventoryInput(for: fixture.scenario.player.id).editor(key: "Inventory", path: [], dataVersion: 3955)
                let entries = try InventoryEditing.items(XCTUnwrap(fixture.players.selected).player, key: "Inventory")
                editor.choose(3, entries: Dictionary(uniqueKeysWithValues: entries.map { ($0["Slot"]!.integer!, $0) }))
                editor.countText = "9"
            }
            let history = fixture.editing.editHistory.presentation
            let state = fixture.players.historyState
            fixture.editing.restoreHistory(to: 0)
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.presentation, history)
            XCTAssertEqual(fixture.players.historyState, state)
            let unchangedBlock = try await fixture.block()
            XCTAssertEqual(unchangedBlock, "minecraft:glass")
            await fixture.session.shutdown()
        }
    }

    func testCancellationAndReopeningRejectAQueuedHistoryReadBeforeWorldMutation() async throws {
        for reopening in [false, true] {
            let fixture = try await Fixture(nested: false)
            defer { fixture.scenario.remove() }
            try await fixture.fill()
            try await fixture.move(fixture.scenario.player.id)
            try await fixture.evict()
            let history = fixture.editing.editHistory.presentation
            let occupied = expectation(description: "Player worker held")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let held = Task {
                try await fixture.players.worker.run {
                    occupied.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [occupied], timeout: 5)
            fixture.editing.restoreHistory(to: 0)
            try await waitForQueuedWork(fixture.players.worker, 2)
            XCTAssertTrue(fixture.editing.editHistory.running)
            try await fixture.editing.editHistory.travel(to: 0, document: fixture.editing.document, id: UUID()) { _ in XCTFail("Concurrent history moved") }
            XCTAssertEqual(fixture.editing.editHistory.presentation, history)
            if reopening { fixture.players.world = fixture.scenario.world } else { fixture.editing.cancel() }
            release.signal()
            _ = try await held.value
            await fixture.editing.waitForAction()
            XCTAssertEqual(fixture.editing.editHistory.presentation, history)
            let unchangedBlock = try await fixture.block()
            XCTAssertEqual(unchangedBlock, "minecraft:glass")
            XCTAssertFalse(fixture.editing.editHistory.running)
            XCTAssertNil(fixture.players.documentData(for: fixture.scenario.player.id))
            await fixture.session.shutdown()
        }
    }

    private func inventoryEmpty(_ root: NBT) -> NBT? {
        root["Inventory"]?.items.first { $0["Slot"]?.integer == 103 }?["components"]?["mod:foreign"]?["empty"]
    }

    @MainActor private final class Fixture {
        let scenario: PlayerSaveScenario
        let session: DocumentSession
        let editing: EditingSession
        let others: [String]
        var players: PlayerSession { session.players }
        private let point = BlockPosition(x: 1, y: 1, z: 1)

        init(nested: Bool) async throws {
            scenario = try PlayerSaveScenario(nested: nested, rich: true)
            others = (0..<17).map { String(format: "00000000-0000-0000-0000-%012d", $0 + 1) }
            let folder = scenario.world.appendingPathComponent("playerdata")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for id in others {
                let root = try SNBT.decode("{DataVersion:3955,Pos:[0d,70d,0d],Dimension:'minecraft:overworld',Inventory:[]}")
                try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: folder.appendingPathComponent(id + ".dat"))
            }
            session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
            session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
            await session.waitForOpening()
            editing = try XCTUnwrap(session.editing, session.details)
            await session.players.loadIfNeeded()
            let chosen = await session.players.choose(scenario.player.id)
            XCTAssertTrue(chosen, session.players.status)
        }

        func fill() async throws {
            _ = try await editing.document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
            await editing.refreshStatus()
        }

        func move(_ id: String, offset: Int = 0) async throws {
            let accepted = await session.applyPlayerSupport(
                .move(.init(position: SIMD3(20 + Double(offset), 82, -7), dimension: "minecraft:overworld")), id: id)
            XCTAssertTrue(accepted, players.status)
            let saved = await players.save(id)
            XCTAssertTrue(saved, players.status)
        }

        func evict() async throws {
            for id in others {
                let chosen = await players.choose(id)
                XCTAssertTrue(chosen, players.status)
            }
            XCTAssertNil(players.documentText(for: scenario.player.id))
            XCTAssertLessThanOrEqual(players.players.count, 16)
        }

        func block() async throws -> String? {
            try await editing.document.column(point.column)?.sections[0]?.state(1, 1, 1).name
        }
    }
}
