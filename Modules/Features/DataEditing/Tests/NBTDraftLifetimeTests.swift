import DataEditing
import WorldModel
import XCTest

@MainActor final class NBTDraftLifetimeTests: XCTestCase {
    func testLateAcceptanceCannotChangeAReplacementDraftAtTheSameTarget() throws {
        for reload in [false,true] {
            let drafts = NBTDraftSession(),target = NBTDraftSession.Target.block(.zero)
            _ = drafts.install(target,revision: 0,text: "{Value:1L}",reload: false)
            drafts.blockText = "{Value:2L}"
            let accepted = try XCTUnwrap(drafts.current(target))
            if !reload { drafts.discard() }
            let replacement = drafts.install(target,revision: 1,text: "{Value:3L}",reload: reload)
            let revision = drafts.revision
            drafts.accept(accepted)
            let current = try XCTUnwrap(drafts.current(target))
            XCTAssertEqual(current.id,replacement.id)
            XCTAssertEqual(current.text,"{Value:3L}"); XCTAssertEqual(current.baseline,"{Value:3L}")
            XCTAssertFalse(current.isDirty); XCTAssertEqual(drafts.revision,revision)
        }
    }

    func testAcceptanceUpdatesOnlyTheBaselineWhenTheSameOwnerHasNewerInput() throws {
        let drafts = NBTDraftSession(),target = NBTDraftSession.Target.block(.zero)
        _ = drafts.install(target,revision: 0,text: "{Value:1L}",reload: false)
        drafts.blockText = "{Value:2L}"
        let accepted = try XCTUnwrap(drafts.current(target))
        drafts.blockText = "{Value:3L}"
        drafts.accept(accepted)
        let current = try XCTUnwrap(drafts.current(target))
        XCTAssertEqual(current.id,accepted.id)
        XCTAssertEqual(current.text,"{Value:3L}"); XCTAssertEqual(current.baseline,"{Value:2L}")
        XCTAssertTrue(current.isDirty)
        XCTAssertTrue(drafts.discard(current)); XCTAssertEqual(drafts.blockText,"{Value:2L}")
    }
}
