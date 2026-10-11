import DataEditing
import XCTest
@testable import Shell

final class IndividualCountInputTests: XCTestCase {
    func testTemplateNBTReadPreservesANewerCount() {
        var input = IndividualCountInput()
        XCTAssertTrue(input.receive(64,revision: input.revision,editing: false))
        let reading = input.revision
        input.edit(9)
        XCTAssertFalse(input.receive(1,revision: reading,editing: false))
        XCTAssertEqual(input.value,9)
    }

    func testReenteringTheSameNumberStillProtectsTheInput() {
        var input = IndividualCountInput()
        XCTAssertTrue(input.receive(64,revision: input.revision,editing: false))
        let reading = input.revision
        input.edit(64)
        XCTAssertFalse(input.receive(1,revision: reading,editing: false))
        XCTAssertEqual(input.value,64)
    }

    func testFocusedCountKeepsUncommittedTextUntilTheFieldIsAvailable() {
        var input = IndividualCountInput()
        let reading = input.revision
        XCTAssertFalse(input.receive(64,revision: reading,editing: true))
        XCTAssertEqual(input.value,1)
        XCTAssertTrue(input.receive(64,revision: reading,editing: false))
        XCTAssertEqual(input.value,64)
    }
}
