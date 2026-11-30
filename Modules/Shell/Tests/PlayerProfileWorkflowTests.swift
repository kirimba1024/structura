import DataEditing
import DataUI
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class PlayerProfileWorkflowTests: XCTestCase {
    func testSavePlayerValidatesAndAcceptsPendingTreeInput() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = PlayerSession()
        session.world = scenario.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded, session.status)
        await session.choose(scenario.player.id)
        let input = session.treeInput(for: scenario.player.id)
        let value = try XCTUnwrap(scenario.player.player["Health"])
        input.choose(NBTOutline.row(value, path: [.key("Health")]), value: value, source: session.text)
        input.field?.draft = "-1"
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertTrue(session.hasUnacceptedInput(for: scenario.player.id))
        let refused = await session.save()
        XCTAssertFalse(refused)
        XCTAssertEqual(input.field?.draft, "-1")
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        input.field?.draft = "9.25"
        let saved = await session.save()
        XCTAssertTrue(saved, session.status)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player["Health"], .float(9.25))
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player["Foreign"], scenario.player.player["Foreign"])
        session.reset()
        XCTAssertFalse(input.busy)
        XCTAssertFalse(session.treeInput(for: scenario.player.id) === input)
    }

    func testTypedFieldsInventoryAndEquipmentSaveTheWholeRichProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = PlayerSession()
        session.world = scenario.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded, session.status)
        await session.choose(scenario.player.id)
        let fields = NBTFieldSession(worker: session.worker)
        let changes: [([NBTPath.Component], String)] = [
            ([.key("Pos"), .index(0)], "-18.125"), ([.key("Rotation"), .index(0)], "63.5"),
            ([.key("Health")], "9.25"), ([.key("foodLevel")], "19"),
        ]
        for (path, draft) in changes {
            session.text = try await fields.replacing(session.text, at: path, with: draft, player: true)
        }
        let input = session.inventoryInput(for: scenario.player.id)
        let inventory = input.editor(key: "Inventory", path: [], dataVersion: scenario.player.dataVersion)
        for (slot, item, count) in [(3, "minecraft:diamond", 9), (103, "minecraft:golden_helmet", 1)] {
            let root = try SNBT.decode(session.text)
            let entries = try InventoryEditing.items(root, key: "Inventory")
            var indexed: [Int: NBT] = [:]
            for entry in entries { indexed[try XCTUnwrap(entry["Slot"]?.integer)] = entry }
            inventory.choose(slot, entries: indexed)
            inventory.item = item
            inventory.countText = String(count)
            try await session.acceptInventoryInput(for: scenario.player.id)
        }
        let expected = try expectedProfile(scenario.player.player)
        XCTAssertEqual(try SNBT.decode(session.text).preservingEmptyListTypes(from: scenario.player.player), expected)
        XCTAssertEqual(inventory.selected, 103)
        XCTAssertEqual(inventory.item, "minecraft:golden_helmet")
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        let beforeInvalid = session.text
        for (path, draft) in [([NBTPath.Component.key("Health")], "-1"), ([.key("Pos"), .index(0)], "oops"), ([.key("Rotation"), .index(1)], "91")] {
            do {
                _ = try await fields.replacing(session.text, at: path, with: draft, player: true)
                XCTFail("Accepted invalid \(path): \(draft)")
            } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
            XCTAssertEqual(session.text, beforeInvalid)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        }
        let saved = await session.save()
        XCTAssertTrue(saved, session.status)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(session.chosen, scenario.player.id)
        XCTAssertEqual(inventory.selected, 103)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, expected)
        let reopened = PlayerSession()
        reopened.world = scenario.world
        let reloaded = await reopened.reload()
        XCTAssertTrue(reloaded, reopened.status)
        XCTAssertEqual(try SNBT.decode(reopened.text).preservingEmptyListTypes(from: expected), expected)
        XCTAssertEqual(reopened.selected?.player, expected)
    }

    private func expectedProfile(_ original: NBT) throws -> NBT {
        guard case .compound(var fields) = original else { throw WorldError.invalid("Player compound") }
        let foreign = try XCTUnwrap(original["Foreign"])
        fields["Pos"] = .list(type: 6, [.double(-18.125), .double(70.5), .double(-9.75)])
        fields["Rotation"] = .list(type: 5, [.float(63.5), .float(-17.25)])
        fields["Health"] = .float(9.25)
        fields["foodLevel"] = .int(19)
        fields["Inventory"] = .list(
            type: 10,
            [
                .compound(["Slot": .byte(-106), "id": .string("minecraft:shield"), "count": .int(1), "components": .compound(["mod:offhand": .short(321)])]),
                .compound(["Slot": .byte(3), "id": .string("minecraft:diamond"), "count": .int(9), "components": .compound(["mod:custom": .long(123)])]),
                .compound(["Slot": .byte(103), "id": .string("minecraft:golden_helmet"), "count": .int(1), "components": .compound(["mod:foreign": foreign])]),
            ])
        return .compound(fields)
    }
}
