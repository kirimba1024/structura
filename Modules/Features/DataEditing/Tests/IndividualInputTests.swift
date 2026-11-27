import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import WorldModel
import XCTest

@MainActor final class IndividualInputTests: XCTestCase {
    func testDirtyPreviewAndSnapshotsCompareExactTextBytes() {
        let value = IndividualTemplate(kind: .item, state: .air, text: "{Foreign:'\u{e9}'}", dataVersion: 3955)
        let input = IndividualInput(value: value, source: "Fixture", name: "Item", identifier: "minecraft:diamond")
        input.acceptPreview(value)
        XCTAssertFalse(input.isModified)
        XCTAssertTrue(input.previewIsCurrent)
        input.value.text = "{Foreign:'e\u{301}'}"
        XCTAssertEqual(input.value.text, value.text)
        XCTAssertTrue(input.isModified)
        XCTAssertFalse(input.previewIsCurrent)
        XCTAssertFalse(input.matches(value))
        input.acceptPreview(input.value)
        XCTAssertTrue(input.previewIsCurrent)
        XCTAssertTrue(input.isModified)
    }

    func testPreparationAcceptsQuantityAndTypedRootTogetherAndReusesTheReadyRoot() async throws {
        let input = try makeInput()
        input.count.edit(9)
        var expected = input.snapshot
        let worker = WorkPool(name: "Individual input", count: 1)
        let candidate = try await input.prepare(worker: worker, catalog: nil, expected: &expected, current: { true })
        let prepared = try XCTUnwrap(candidate)
        XCTAssertTrue(input.accept(prepared, previewing: true))
        XCTAssertEqual(IndividualCountInput.amount(in: prepared.clipboard.entities?.first), 9)
        XCTAssertEqual(prepared.clipboard.entities?.first?["Foreign"], .long(9_007_199_254_740_993))
        XCTAssertEqual(prepared.clipboard.entities?.first?["Empty"], .list(type: 12, []))
        XCTAssertTrue(input.previewIsCurrent)
        XCTAssertFalse(input.count.hasChanges)
        let revision = input.properties.roots.revision
        expected = input.snapshot
        let repeated = try await input.prepare(worker: worker, catalog: nil, expected: &expected, current: { true })
        XCTAssertTrue(input.accept(try XCTUnwrap(repeated), previewing: true))
        XCTAssertEqual(input.properties.roots.revision, revision)
    }

    func testPreparedInputRejectsNewQuantityTextVersionBaselineAndAnotherOwner() async throws {
        let worker = WorkPool(name: "Individual freshness", count: 1)
        for change in ["quantity", "quantity replacement", "text", "version", "baseline", "owner"] {
            let input = try makeInput()
            var expected = input.snapshot
            let candidate = try await input.prepare(worker: worker, catalog: nil, expected: &expected, current: { true })
            let prepared = try XCTUnwrap(candidate)
            switch change {
            case "quantity": input.count.edit(7)
            case "quantity replacement": input.count = IndividualCountInput(7)
            case "text": input.value.text += " "
            case "version":
                input.value = IndividualTemplate(
                    kind: input.value.kind, state: input.value.state, text: input.value.text, dataVersion: 3700, baseline: input.value.baseline)
            case "baseline": input.value.baseline = .compound(["Foreign": .byte(1)])
            default:
                let other = IndividualInput(value: input.value, source: "Other", name: input.name, identifier: input.identifier)
                XCTAssertFalse(other.accept(prepared), change)
                continue
            }
            XCTAssertFalse(input.accept(prepared), change)
        }
    }

    func testInactivePreparationCannotChangeTheInput() async throws {
        let input = try makeInput()
        var expected = input.snapshot
        let candidate = try await input.prepare(worker: .inventory, catalog: nil, expected: &expected, current: { false })
        XCTAssertNil(candidate)
        XCTAssertTrue(input.matches(expected))
        XCTAssertFalse(input.previewIsCurrent)
    }

    func testCatalogFailureKeepsTheInputAndOriginalReason() async throws {
        let value = IndividualTemplate(kind: .block, state: .init(name: "minecraft:stone", properties: [:]), text: "", dataVersion: 3955)
        let input = IndividualInput(value: value, source: "Fixture", name: "Stone", identifier: "minecraft:stone")
        var expected = input.snapshot
        do {
            _ = try await input.prepare(
                worker: .inventory, catalog: .failure(WorldError.invalid("Template catalog refused")), expected: &expected, current: { true })
            XCTFail("Expected the supplied catalog failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Template catalog refused"))
        }
        XCTAssertTrue(input.matches(expected))
        XCTAssertFalse(input.previewIsCurrent)
    }

    private func makeInput() throws -> IndividualInput {
        let original = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: 3955)
        guard case .compound(var fields) = try SNBT.decode(original.text) else { throw WorldError.invalid("Item fixture") }
        fields["Foreign"] = .long(9_007_199_254_740_993)
        fields["Empty"] = .list(type: 12, [])
        let root = NBT.compound(fields)
        let value = IndividualTemplate(kind: .item, state: .air, text: try SNBT.encode(root), dataVersion: 3955, baseline: root)
        return IndividualInput(value: value, source: "Fixture", name: "Diamond", identifier: "minecraft:diamond")
    }
}
