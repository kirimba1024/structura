import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@MainActor final class NBTDraftLifetimeTests: XCTestCase {
    func testHistoryKeepsValuesWithoutRetainingFinishedInputControllers() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        var live: NBTDraftSession.Draft? = drafts.install(target, revision: 0, text: "{Health:20f}", reload: false)
        weak let inventory = live?.inventory
        weak let tree = live?.tree
        drafts.blockText = "{Health:7f}"
        let snapshot = try XCTUnwrap(drafts.capture(target))
        let history = drafts.historyState
        live = nil
        drafts.discard()
        XCTAssertNil(inventory)
        XCTAssertNil(tree)
        XCTAssertEqual(snapshot.text, "{Health:7f}")
        XCTAssertTrue(snapshot.isDirty)
        drafts.restoreHistory(history, revision: 1)
        XCTAssertEqual(drafts.current(target)?.text, snapshot.text)
        XCTAssertTrue(drafts.isDirty)
        XCTAssertNotNil(drafts.current(target)?.inventory)
    }

    func testCapturedPropertyInputDoesNotBecomeCleanWhenTheLiveFieldIsDiscarded() async throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let source = "{id:'minecraft:cow',Pos:[0d,0d,0d],Health:20f}"
        let draft = drafts.install(target, revision: 0, text: source, reload: false)
        await draft.properties.refresh(source, dataVersion: 3955)
        let clean = try XCTUnwrap(drafts.capture(target))
        let health = try XCTUnwrap(draft.properties.fields.first { $0.path == [.key("Health")] })
        draft.properties.edit("7", property: health)
        let changed = try XCTUnwrap(drafts.capture(target))
        XCTAssertFalse(clean.hasCapturedChanges)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertTrue(drafts.discard(changed))
        XCTAssertTrue(changed.isDirty)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertFalse(try XCTUnwrap(drafts.capture(target)).hasCapturedChanges)
    }

    func testCapturedTreeInputDoesNotFollowTheLiveFieldAfterDiscard() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let source = "{Health:20f,Foreign:9007199254740993L}"
        let draft = drafts.install(target, revision: 0, text: source, reload: false)
        let clean = try XCTUnwrap(drafts.capture(target))
        let value = try XCTUnwrap(SNBT.decode(source)["Health"])
        draft.tree.choose(NBTOutline.row(value, path: [.key("Health")]), value: value, source: source)
        draft.tree.field?.draft = "7"
        let changed = try XCTUnwrap(drafts.capture(target))
        XCTAssertFalse(clean.hasCapturedChanges)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertTrue(drafts.discard(changed))
        XCTAssertTrue(changed.isDirty)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertFalse(try XCTUnwrap(drafts.capture(target)).hasCapturedChanges)
        XCTAssertEqual(drafts.blockText, source)
    }

    func testCapturedInventoryInputRemainsIndependentOfLiveChangesAndDiscard() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let draft = drafts.install(target, revision: 0, text: "{Items:[]}", reload: false)
        let clean = try XCTUnwrap(drafts.capture(target))
        let editor = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [:])
        editor.item = "minecraft:diamond"
        editor.countText = "2"
        let changed = try XCTUnwrap(drafts.capture(target))
        XCTAssertFalse(clean.isDirty)
        XCTAssertFalse(clean.hasCapturedChanges)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertTrue(drafts.discard(changed))
        XCTAssertTrue(changed.isDirty)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertFalse(try XCTUnwrap(drafts.capture(target)).hasCapturedChanges)
    }

    func testLateAcceptanceCannotChangeAReplacementDraftAtTheSameTarget() throws {
        for reload in [false, true] {
            let drafts = NBTDraftSession()
            let target = NBTDraftSession.Target.block(.zero)
            _ = drafts.install(target, revision: 0, text: "{Value:1L}", reload: false)
            drafts.blockText = "{Value:2L}"
            let accepted = try XCTUnwrap(drafts.capture(target))
            if !reload { drafts.discard() }
            let replacement = drafts.install(target, revision: 1, text: "{Value:3L}", reload: reload)
            let revision = drafts.revision
            drafts.accept(accepted)
            let current = try XCTUnwrap(drafts.capture(target))
            XCTAssertEqual(current.id, replacement.id)
            XCTAssertEqual(current.text, "{Value:3L}")
            XCTAssertEqual(current.baseline, "{Value:3L}")
            XCTAssertFalse(current.isDirty)
            XCTAssertEqual(drafts.revision, revision)
        }
    }

    func testAcceptanceUpdatesOnlyTheBaselineWhenTheSameOwnerHasNewerInput() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        _ = drafts.install(target, revision: 0, text: "{Value:1L}", reload: false)
        drafts.blockText = "{Value:2L}"
        let accepted = try XCTUnwrap(drafts.capture(target))
        drafts.blockText = "{Value:3L}"
        drafts.accept(accepted)
        let current = try XCTUnwrap(drafts.capture(target))
        XCTAssertEqual(current.id, accepted.id)
        XCTAssertEqual(current.text, "{Value:3L}")
        XCTAssertEqual(current.baseline, "{Value:2L}")
        XCTAssertTrue(current.isDirty)
        XCTAssertTrue(drafts.discard(current))
        XCTAssertEqual(drafts.blockText, "{Value:2L}")
    }
}
