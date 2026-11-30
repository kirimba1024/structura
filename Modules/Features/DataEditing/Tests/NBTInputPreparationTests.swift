import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class NBTInputPreparationTests: XCTestCase {
    func testSaveKeepsAllPlayerInputWhenInventoryIsInvalid() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        let loaded = await players.reload()
        XCTAssertTrue(loaded, players.status)
        let id = scenario.player.id
        let text = players.text
        let tree = players.treeInput(for: id)
        tree.choose(NBTOutline.row(.long(42), path: [.key("CustomPlayer")]), value: .long(42), source: text)
        tree.field?.draft = "43L"
        let properties = players.propertyInput(for: id)
        await properties.refresh(text, player: true, dataVersion: 3955)
        let health = try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] })
        properties.edit("9.25", property: health)
        let inventory = players.inventoryInput(for: id)
        let slot = inventory.editor(key: "Inventory", path: [], dataVersion: 3955)
        let stack = try XCTUnwrap(SNBT.decode(text)["Inventory"]?.items.first { $0["Slot"] == .byte(3) })
        slot.choose(3, entries: [3: stack])
        slot.countText = "bad"
        let pendingField = tree.field
        let pendingProperties = properties.snapshot
        let pendingInventory = inventory.snapshot

        let failed = await players.save(id)
        XCTAssertFalse(failed)
        XCTAssertEqual(players.text, text)
        XCTAssertEqual(tree.field, pendingField)
        XCTAssertEqual(properties.snapshot, pendingProperties)
        XCTAssertEqual(inventory.snapshot, pendingInventory)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)

        slot.countText = "9"
        let saved = await players.save(id)
        XCTAssertTrue(saved, players.status)
        let stored = try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.id == id })
        XCTAssertEqual(stored.player["CustomPlayer"], .long(43))
        XCTAssertEqual(stored.player["Health"], .float(9.25))
        XCTAssertEqual(stored.player["Inventory"]?.items.first { $0["Slot"] == .byte(3) }?["count"], .int(9))
        XCTAssertEqual(stored.player["Foreign"], scenario.player.player["Foreign"])
        let field = try XCTUnwrap(tree.field)
        XCTAssertEqual(field.row.path, [.key("CustomPlayer")])
        XCTAssertEqual(field.source, players.text)
        XCTAssertEqual(field.draft, "43L")
        XCTAssertFalse(tree.hasChanges)
    }

    func testSaveRefreshesAnUneditedSelectedFieldFromTheAcceptedRoot() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        let loaded = await players.reload()
        XCTAssertTrue(loaded, players.status)
        let id = scenario.player.id
        let text = players.text
        let path: [NBTPath.Component] = [.key("Health")]
        let tree = players.treeInput(for: id)
        tree.choose(NBTOutline.row(.float(17.5), path: path), value: .float(17.5), source: text)
        XCTAssertFalse(tree.hasChanges)
        let properties = players.propertyInput(for: id)
        await properties.refresh(text, player: true, dataVersion: 3955)
        properties.edit("9.25", property: try XCTUnwrap(properties.fields.first { $0.path == path }))

        let saved = await players.save(id)
        XCTAssertTrue(saved, players.status)
        let field = try XCTUnwrap(tree.field)
        XCTAssertEqual(field.row.path, path)
        XCTAssertEqual(field.source, players.text)
        XCTAssertEqual(field.draft, NBTOutline.editingText(.float(9.25)))
        XCTAssertFalse(tree.hasChanges)
    }

    func testSetFieldAcceptsTheSameOperationBeforeItsNextApply() async throws {
        let tree = NBTTreeInput()
        let properties = NBTPropertiesInputSession(roots: tree.roots)
        let inventory = InventoryInputSession(roots: tree.roots)
        var text = "{Health:20f,foodLevel:20,Foreign:42L,Inventory:[]}"
        await properties.refresh(text, player: true, dataVersion: 3955)
        properties.edit("18", property: try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] }))
        tree.choose(NBTOutline.row(.int(20), path: [.key("foodLevel")]), value: .int(20), source: text)
        tree.field?.draft = "15"
        try await NBTInputPreparation.setField(
            current: { text }, update: { text = $0 }, tree: tree, properties: properties, inventory: inventory, worker: .inventory, player: true)
        let root = try SNBT.decode(text)
        XCTAssertEqual(root["Health"], .float(18))
        XCTAssertEqual(root["foodLevel"], .int(15))
        XCTAssertEqual(root["Foreign"], .long(42))
        XCTAssertFalse(properties.hasChanges)
        XCTAssertFalse(tree.hasChanges)
        XCTAssertEqual(tree.field?.row.path, [.key("foodLevel")])
        let prepared = try await NBTInputPreparation.prepare(
            current: { text }, tree: tree, properties: properties, inventory: inventory, worker: .inventory, player: true)
        XCTAssertEqual(prepared.root, root)
    }

    func testSetFieldRefusesConflictsInvalidInputAndSeparateRawChangesWithoutPartialAcceptance() async throws {
        for change in ["conflict", "invalid", "raw"] {
            let tree = NBTTreeInput()
            let properties = NBTPropertiesInputSession(roots: tree.roots)
            let inventory = InventoryInputSession(roots: tree.roots)
            var text = "{Health:20f,foodLevel:20,Foreign:42L}"
            await properties.refresh(text, player: true, dataVersion: 3955)
            properties.edit("18", property: try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] }))
            let path: [NBTPath.Component] = [.key(change == "conflict" ? "Health" : "foodLevel")]
            let value: NBT = change == "conflict" ? .float(20) : .int(20)
            tree.choose(NBTOutline.row(value, path: path), value: value, source: text)
            tree.field?.draft = change == "invalid" ? "wrong" : "15"
            if change == "raw" { text += " " }
            let original = text
            let field = tree.field
            let snapshot = properties.snapshot
            do {
                try await NBTInputPreparation.setField(
                    current: { text }, update: { text = $0 }, tree: tree, properties: properties, inventory: inventory, worker: .inventory, player: true)
                XCTFail("Conflicting input accepted: \(change)")
            } catch {}
            XCTAssertEqual(text, original)
            XCTAssertEqual(properties.snapshot, snapshot)
            XCTAssertEqual(tree.field, field)
        }
    }

    func testAcceptanceKeepsNewInventorySelectionAndRejectsNewSlotInput() async throws {
        let tree = NBTTreeInput()
        let properties = NBTPropertiesInputSession(roots: tree.roots)
        let inventory = InventoryInputSession(roots: tree.roots)
        var text = "{Air:300s,Inventory:[{id:\"minecraft:stone\",count:7,Slot:3b},{id:\"minecraft:book\",count:1,Slot:5b}]}"
        let entries = try XCTUnwrap(SNBT.decode(text)["Inventory"]?.items)
        let slots = [3: try XCTUnwrap(entries.first), 5: try XCTUnwrap(entries.last)]
        let slot = inventory.editor(key: "Inventory", path: [], dataVersion: 3955)
        slot.choose(3, entries: slots)
        XCTAssertTrue(inventory.snapshot.isEmpty)
        tree.choose(NBTOutline.row(.short(300), path: [.key("Air")]), value: .short(300), source: text)
        tree.field?.draft = "200"
        let prepared = try await NBTInputPreparation.prepare(
            current: { text }, tree: tree, properties: properties, inventory: inventory, worker: .inventory)
        slot.choose(5, entries: slots)

        try prepared.accept(current: { text }, update: { text = $0 })
        XCTAssertEqual(try SNBT.decode(text)["Air"], .short(200))
        XCTAssertEqual(slot.selected, 5)
        XCTAssertEqual(slot.item, "minecraft:book")

        slot.countText = "2"
        let before = text
        let pending = try await NBTInputPreparation.prepare(
            current: { text }, tree: tree, properties: properties, inventory: inventory, worker: .inventory)
        slot.countText = "3"
        XCTAssertThrowsError(try pending.accept(current: { text }, update: { text = $0 }))
        XCTAssertEqual(text, before)
        XCTAssertEqual(slot.countText, "3")
    }

    func testInvalidInventoryKeepsTheTreePropertiesAndRawTogether() async throws {
        let roots = NBTRootSession()
        let tree = NBTTreeInput(roots: roots)
        let properties = NBTPropertiesInputSession(roots: roots)
        let inventory = InventoryInputSession(roots: roots)
        let text = "{Health:20f,Air:300s,Inventory:[{id:\"minecraft:stone\",count:7,Slot:3b}]}"
        tree.choose(NBTOutline.row(.short(300), path: [.key("Air")]), value: .short(300), source: text)
        tree.field?.draft = "200"
        await properties.refresh(text, dataVersion: 3955)
        properties.edit("12", property: try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] }))
        let slot = inventory.editor(key: "Inventory", path: [], dataVersion: 3955)
        let stack = try XCTUnwrap(SNBT.decode(text)["Inventory"]?.items.first)
        slot.choose(3, entries: [3: stack])
        slot.countText = "wrong"
        let field = tree.field
        let propertySnapshot = properties.snapshot
        let inventorySnapshot = inventory.snapshot
        do {
            _ = try await NBTInputPreparation.prepare(current: { text }, tree: tree, properties: properties, inventory: inventory, worker: .inventory)
            XCTFail("Invalid count accepted")
        } catch {}
        XCTAssertEqual(tree.field, field)
        XCTAssertEqual(properties.snapshot, propertySnapshot)
        XCTAssertEqual(inventory.snapshot, inventorySnapshot)
        slot.countText = "9"
        let prepared = try await NBTInputPreparation.prepare(current: { text }, tree: tree, properties: properties, inventory: inventory, worker: .inventory)
        XCTAssertEqual(prepared.root["Health"], .float(12))
        XCTAssertEqual(prepared.root["Air"], .short(200))
        XCTAssertEqual(prepared.root["Inventory"]?.items.first?["count"], .int(9))
        XCTAssertTrue(tree.hasChanges)
        var accepted = text
        try prepared.accept(current: { accepted }, update: { accepted = $0 })
        XCTAssertEqual(accepted, prepared.text)
        XCTAssertFalse(tree.hasChanges)
        XCTAssertFalse(properties.hasChanges)
        XCTAssertFalse(inventory.hasChanges)
    }

    func testConflictingPathsAreNotAppliedInAnArbitraryOrder() async throws {
        let tree = NBTTreeInput()
        let properties = NBTPropertiesInputSession(roots: tree.roots)
        let inventory = InventoryInputSession(roots: tree.roots)
        let text = "{Health:20f}"
        tree.choose(NBTOutline.row(.float(20), path: [.key("Health")]), value: .float(20), source: text)
        tree.field?.draft = "10"
        await properties.refresh(text, dataVersion: 3955)
        properties.edit("12", property: try XCTUnwrap(properties.fields.first))
        do {
            _ = try await NBTInputPreparation.prepare(current: { text }, tree: tree, properties: properties, inventory: inventory, worker: .inventory)
            XCTFail("Conflicting paths accepted")
        } catch {}
        XCTAssertEqual(tree.field?.draft, "10")
        XCTAssertTrue(properties.hasChanges)
    }

    func testResetOfAnItemPreservesUnrelatedProperties() async throws {
        let input = NBTPropertiesInputSession()
        let text = "{Health:20f,Inventory:[{id:\"minecraft:stone\",count:1,Slot:0b,components:{\"minecraft:damage\":2}}]}"
        await input.refresh(text, dataVersion: 3955, focusPath: [.key("Inventory"), .index(0)])
        let damage = try XCTUnwrap(input.fields.first { $0.path.last == .key("minecraft:damage") })
        input.edit("4", property: damage)
        await input.refresh(text, dataVersion: 3955)
        let health = try XCTUnwrap(input.fields.first { $0.path == [.key("Health")] })
        input.edit("12", property: health)
        input.discard(in: [.key("Inventory"), .index(0)])
        XCTAssertEqual(input.text(for: health), "12")
        XCTAssertEqual(input.text(for: damage), "2")
        XCTAssertTrue(input.hasChanges)
        XCTAssertFalse(input.hasChanges(in: [.key("Inventory"), .index(0)]))
    }
}
