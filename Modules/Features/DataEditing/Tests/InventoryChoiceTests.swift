import Concurrency
import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@MainActor final class InventoryChoiceTests: XCTestCase {
    func testRefreshingAnInventoryKeepsItsWorkingSlotAndReloadDiscardsOnlyTheInput() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let stack: NBT = .compound(["Slot": .byte(16), "id": .string("minecraft:diamond"), "count": .int(1)])
        let source = try SNBT.encode(.compound(["Items": .list(type: 10, [stack]), "Foreign": .long(99)]))
        let first = drafts.install(target, revision: 0, text: source, reload: false)
        let initial = first.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        initial.choose(16, entries: [16: stack])
        let refreshed = drafts.install(target, revision: 1, text: source, reload: false)
        let next = refreshed.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        XCTAssertFalse(initial === next)
        XCTAssertEqual(next.selected, 16)
        next.reconcile(entries: [16: stack])
        XCTAssertEqual(next.item, "minecraft:diamond")
        XCTAssertFalse(drafts.isDirty)
        next.countText = "many"
        let retained = drafts.install(target, revision: 2, text: source, reload: false)
        XCTAssertEqual(retained.id, refreshed.id)
        XCTAssertEqual(next.countText, "many")
        let reloaded = drafts.install(target, revision: 2, text: source, reload: true)
        let clean = reloaded.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        clean.reconcile(entries: [16: stack])
        XCTAssertFalse(clean === next)
        XCTAssertEqual(clean.selected, 16)
        XCTAssertEqual(clean.countText, "1")
        XCTAssertFalse(drafts.isDirty)
        let other = drafts.install(.block(BlockPosition(x: 1, y: 0, z: 0)), revision: 2, text: source, reload: false)
        XCTAssertEqual(other.inventory.editor(key: "Items", path: [], dataVersion: 3955).selected, 0)
    }

    func testEmptySlotStaysCleanAndChoosingStoneOneCreatesTheSourceVersionsStack() async throws {
        for version in [3700, 3955] {
            let input = InventoryInputSession()
            let editor = input.editor(key: "Items", path: [], dataVersion: version)
            var text = "{id:'minecraft:chest',Items:[],Foreign:9007199254740993L}"
            editor.reconcile(entries: [:])
            XCTAssertEqual(editor.item, "")
            XCTAssertEqual(editor.count, 1)
            XCTAssertFalse(input.hasChanges)
            editor.item = "minecraft:stone"
            XCTAssertTrue(input.hasChanges)
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            let root = try SNBT.decode(text)
            let stack = try XCTUnwrap(root["Items"]?.items.first)
            XCTAssertEqual(root["Items"]?.items.count, 1)
            XCTAssertEqual(stack["id"], .string("minecraft:stone"))
            XCTAssertEqual(stack["Slot"], .byte(0))
            XCTAssertEqual(ItemStackSchema.countTag(in: stack), version < 3837 ? .byte(1) : .int(1))
            XCTAssertEqual(root["Foreign"], .long(9_007_199_254_740_993))
            XCTAssertFalse(input.hasChanges)
        }
    }

    func testQuantityWithoutAnItemCannotCreateAnImplicitStack() async throws {
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: [], dataVersion: 3955)
        var text = "{Items:[]}"
        editor.count = 64
        do {
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("An item must be chosen")
        } catch {}
        XCTAssertEqual(text, "{Items:[]}")
        XCTAssertEqual(editor.item, "")
        XCTAssertEqual(editor.count, 64)
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("Choose an item"))
        editor.item = "minecraft:diamond"
        try await input.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertEqual(try SNBT.decode(text)["Items"]?.items.first?["count"], .int(64))
    }

    func testChangingSlotsAcceptsThePreviousItemAndKeepsMetadataAndNewSlotEmpty() async throws {
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: [], dataVersion: 3955)
        let original = try SNBT.decode("{Slot:0b,id:'minecraft:diamond_sword',count:3,components:{'mod:custom':99L}}")
        var text = try SNBT.encode(.compound(["Items": .list(type: 10, [original]), "Foreign": .long(42)]))
        editor.choose(1, entries: [0: original])
        editor.item = "minecraft:stone"
        editor.select(
            2, entries: [0: original], source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "Save changes to finish.", current: { text },
            accept: { text = $0 })
        await editor.waitUntilIdle()
        XCTAssertEqual(editor.selected, 2)
        XCTAssertEqual(editor.item, "")
        editor.item = "example:machine_part"
        editor.count = 16
        try await input.acceptAll(current: { text }, accept: { text = $0 })
        let root = try SNBT.decode(text)
        let items = try InventoryEditing.items(root)
        XCTAssertEqual(items[0], original)
        XCTAssertEqual(items[1]["id"], .string("minecraft:stone"))
        XCTAssertEqual(items[1]["count"], .int(1))
        XCTAssertEqual(items[2]["id"], .string("example:machine_part"))
        XCTAssertEqual(items[2]["count"], .int(16))
        XCTAssertEqual(root["Foreign"], .long(42))
        XCTAssertFalse(input.hasChanges)
    }

    func testChosenItemSurvivesRefreshAndAConflictingRawSlotIsNotOverwritten() async throws {
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [:])
        editor.item = "minecraft:stone"
        let other = try SNBT.decode("{Slot:0b,id:'minecraft:emerald',count:4,Foreign:99L}")
        var text = try SNBT.encode(.compound(["Items": .list(type: 10, [other])]))
        let source = text
        editor.reconcile(entries: [0: other])
        do {
            try await input.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("A changed slot must be reviewed")
        } catch {}
        XCTAssertEqual(text, source)
        XCTAssertEqual(editor.item, "minecraft:stone")
        XCTAssertEqual(editor.count, 1)
        XCTAssertTrue(input.hasChanges)
    }
}
