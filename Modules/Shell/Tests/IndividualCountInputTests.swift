import DataEditing
import Document
import Formats
import XCTest

@testable import Shell

final class IndividualCountInputTests: XCTestCase {
    func testVersionBoundariesRejectWithoutLosingInputAndAllowCorrection() throws {
        for (version, maximum) in [(3700, 127), (3955, 99)] {
            let template = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: version)
            var input = IndividualCountInput()
            for rejected in [0, maximum + 1] {
                input.edit(String(rejected))
                XCTAssertThrowsError(try input.preparing(template))
                XCTAssertEqual(input.text, String(rejected))
                XCTAssertTrue(input.hasChanges)
            }
            input.edit(String(maximum))
            let changed = try input.preparing(template)
            XCTAssertEqual(ItemStackSchema.countTag(in: try SNBT.decode(changed.text)["Item"])?.integer, maximum)
            XCTAssertNoThrow(try changed.clipboard())
        }
    }

    func testTemplateNBTReadPreservesANewerCount() {
        var input = IndividualCountInput()
        XCTAssertTrue(input.receive(64, revision: input.revision, editing: false))
        let reading = input.revision
        input.edit(9)
        XCTAssertFalse(input.receive(1, revision: reading, editing: false))
        XCTAssertEqual(input.value, 9)
    }

    func testReenteringTheSameNumberStillProtectsTheInput() {
        var input = IndividualCountInput()
        XCTAssertTrue(input.receive(64, revision: input.revision, editing: false))
        let reading = input.revision
        input.edit(64)
        XCTAssertFalse(input.receive(1, revision: reading, editing: false))
        XCTAssertEqual(input.value, 64)
    }

    func testFocusedCountKeepsUncommittedTextUntilTheFieldIsAvailable() {
        var input = IndividualCountInput()
        let reading = input.revision
        XCTAssertFalse(input.receive(64, revision: reading, editing: true))
        XCTAssertEqual(input.value, 1)
        XCTAssertTrue(input.receive(64, revision: reading, editing: false))
        XCTAssertEqual(input.value, 64)
    }
}
