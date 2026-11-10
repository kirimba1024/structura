import DataEditing
import WorldModel
import XCTest

@MainActor final class NBTDraftLifetimeTests: XCTestCase {
    func testCapturedPropertyInputDoesNotBecomeCleanWhenTheLiveFieldIsDiscarded() async throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let source = "{id:'minecraft:cow',Pos:[0d,0d,0d],Health:20f}"
        let draft = drafts.install(target, revision: 0, text: source, reload: false)
        await draft.properties.refresh(source, dataVersion: 3955)
        let clean = try XCTUnwrap(drafts.current(target))
        let health = try XCTUnwrap(draft.properties.fields.first { $0.path == [.key("Health")] })
        draft.properties.edit("7", property: health)
        let changed = try XCTUnwrap(drafts.current(target))
        XCTAssertFalse(clean.hasCapturedChanges)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertTrue(drafts.discard(changed))
        XCTAssertFalse(changed.isDirty)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertFalse(try XCTUnwrap(drafts.current(target)).hasCapturedChanges)
    }

    func testCapturedInventoryInputRemainsIndependentOfLiveChangesAndDiscard() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let draft = drafts.install(target, revision: 0, text: "{Items:[]}", reload: false)
        let clean = try XCTUnwrap(drafts.current(target))
        let editor = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [:])
        editor.item = "minecraft:diamond"
        editor.countText = "2"
        let changed = try XCTUnwrap(drafts.current(target))
        XCTAssertTrue(clean.isDirty)
        XCTAssertFalse(clean.hasCapturedChanges)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertTrue(drafts.discard(changed))
        XCTAssertFalse(changed.isDirty)
        XCTAssertTrue(changed.hasCapturedChanges)
        XCTAssertFalse(try XCTUnwrap(drafts.current(target)).hasCapturedChanges)
    }

    func testLateAcceptanceCannotChangeAReplacementDraftAtTheSameTarget() throws {
        for reload in [false, true] {
            let drafts = NBTDraftSession()
            let target = NBTDraftSession.Target.block(.zero)
            _ = drafts.install(target, revision: 0, text: "{Value:1L}", reload: false)
            drafts.blockText = "{Value:2L}"
            let accepted = try XCTUnwrap(drafts.current(target))
            if !reload { drafts.discard() }
            let replacement = drafts.install(target, revision: 1, text: "{Value:3L}", reload: reload)
            let revision = drafts.revision
            drafts.accept(accepted)
            let current = try XCTUnwrap(drafts.current(target))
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
        let accepted = try XCTUnwrap(drafts.current(target))
        drafts.blockText = "{Value:3L}"
        drafts.accept(accepted)
        let current = try XCTUnwrap(drafts.current(target))
        XCTAssertEqual(current.id, accepted.id)
        XCTAssertEqual(current.text, "{Value:3L}")
        XCTAssertEqual(current.baseline, "{Value:2L}")
        XCTAssertTrue(current.isDirty)
        XCTAssertTrue(drafts.discard(current))
        XCTAssertEqual(drafts.blockText, "{Value:2L}")
    }
}
