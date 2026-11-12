import Document
import Editing
import Formats
import Foundation
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ReplacementFormWorkflowTests: XCTestCase {
    private let area = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 3, y: 1, z: 1))

    func testNoMatchAndSameMaterialStayNeutralUntilParametersProduceAChange() async throws {
        for noMatch in [true, false] {
            try await verifyEmptyReplacement(noMatch: noMatch)
        }
    }

    private func verifyEmptyReplacement(noMatch: Bool) async throws {
        let fixture = try ReplacementTestFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        let document = try await fixture.document()
        let editing = configured(document)
        editing.materialModel.replaceAll = !noMatch
        editing.materialModel.replaceIdentifier = "minecraft:glass"
        editing.materialModel.replacement.blockIdentifier = noMatch ? "minecraft:dirt" : "minecraft:stone"
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.isReplacementPreview)
        XCTAssertTrue(editing.previewHasNoChanges, editing.previewDetail)
        XCTAssertNil(editing.previewFailure)
        XCTAssertNil(editing.replacementFailure)
        XCTAssertNil(editing.projections.failure)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
        XCTAssertEqual(EditorCommand.apply.disabledReason(in: editing), editing.previewDetail)
        let empty = editing.previewHistoryState
        EditorCommand.apply.perform(in: editing)
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.previewHistoryState, empty)
        var status = await document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        editing.materialModel.replaceAll = true
        editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
        editing.refreshReplacement()
        XCTAssertFalse(editing.previewHasNoChanges)
        await editing.previewWork.wait()
        XCTAssertFalse(editing.previewHasNoChanges)
        XCTAssertNil(editing.previewFailure)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        EditorCommand.apply.perform(in: editing)
        await editing.waitForAction()
        status = await document.status()
        XCTAssertTrue(status.isDirty)
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        assertBlocks(try await document.readSelection(area), material: "minecraft:dirt")
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await editing.finish()
    }

    func testUnchangedFillHasNoResultWithAndWithoutTextures() async throws {
        for textures in [true, false] {
            try await verifyUnchangedFill(textures: textures)
        }
    }

    private func verifyUnchangedFill(textures: Bool) async throws {
        let fixture = try ReplacementTestFixture()
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = configured(document)
        if !textures { editing.exportMaterials = nil }
        editing.replacePreview(.edit(RegionEdit(selection: area, state: .init(name: "minecraft:stone", properties: [:]))), accepting: nil)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.previewHasNoChanges)
        XCTAssertNil(editing.previewFailure)
        XCTAssertFalse(EditorCommand.apply.enabled(in: editing))
        XCTAssertEqual(EditorCommand.apply.disabledReason(in: editing), editing.previewDetail)
        editing.cancel()
        XCTAssertFalse(editing.previewHasNoChanges)
        await editing.finish()
    }

    func testChangedParametersRejectTheOldPreviewAndCommitOneUndoWithoutSavingTheSource() async throws {
        let fixture = try ReplacementTestFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        let document = try await fixture.document()
        let editing = configured(document)
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.isReplacementPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.materialModel.replacement.blockIdentifier = "minecraft:glass"
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertFalse(editing.submitPreview(immediately: true))
        editing.apply()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        editing.refreshReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        assertBlocks(try await document.readSelection(area), material: "minecraft:glass")
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        assertBlocks(try await document.readSelection(area), material: "minecraft:stone")
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await editing.finish()
    }

    func testInvalidConditionsCanBeCorrectedAndCancelKeepsSettingsWithoutRestarting() async throws {
        let fixture = try ReplacementTestFixture()
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = configured(document)
        editing.proposeReplacement()
        await editing.previewWork.wait()
        editing.materialModel.replacement.filterExpression = "solid &"
        XCTAssertFalse(editing.canApplyPreview)
        editing.refreshReplacement()
        XCTAssertNil(editing.preview)
        XCTAssertNotNil(editing.replacementFailure)
        XCTAssertEqual(editing.materialModel.replacement.filterExpression, "solid &")
        editing.materialModel.replacement.filterExpression = "solid & y=1..1"
        editing.materialModel.replacement.mixture = "3 * dirt; 1 * glass"
        editing.refreshReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.isReplacementPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let input = editing.replacementInput
        editing.cancel()
        editing.refreshReplacement()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.replacementInput, input)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        editing.materialModel.replacement.filterExpression = "nbt.Custom=\"é\""
        let composed = editing.replacementInput
        editing.materialModel.replacement.filterExpression = "nbt.Custom=\"é\""
        XCTAssertNotEqual(editing.replacementInput, composed)
        await editing.finish()
    }

    func testPreviewHistoryRestoresReplacementOwnershipButCannotApplyDifferentInputs() async throws {
        let fixture = try ReplacementTestFixture()
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = configured(document)
        editing.proposeReplacement()
        await editing.previewWork.wait()
        let saved = editing.previewHistoryState
        editing.materialModel.replacement.blockIdentifier = "minecraft:glass"
        editing.refreshReplacement()
        await editing.previewWork.wait()
        editing.restorePreviewHistory(saved)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.isReplacementPreview)
        XCTAssertFalse(editing.canApplyPreview)
        editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.assignSelection(a: .init(x: 4, y: 1, z: 1), b: .init(x: 5, y: 1, z: 1))
        XCTAssertFalse(editing.canApplyPreview)
        editing.refreshReplacement()
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.isReplacementPreview)
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.isReplacementPreview)
        await editing.finish()
    }

    func testImmediateParametersRequireAnotherExplicitCommandAndSourceChoiceKeepsIndependentPaint() async throws {
        let fixture = try ReplacementTestFixture()
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = configured(document)
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.materialModel.mixture = "2 * stone; 1 * dirt"
        editing.materialModel.filterExpression = "y=0..0"
        editing.chooseReplacementSource("minecraft:stone")
        XCTAssertEqual(editing.materialModel.replaceMatch, .exactState)
        editing.materialModel.replaceMatch = .allStates
        editing.chooseReplacementSource("minecraft:stone")
        XCTAssertEqual(editing.materialModel.replaceMatch, .allStates)
        editing.setApplyImmediately(true)
        editing.proposeReplacement()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.materialModel.replacement.blockIdentifier = "minecraft:glass"
        editing.refreshReplacement()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        assertBlocks(try await document.readSelection(area), material: "minecraft:dirt")
        editing.materialModel.replaceAll = true
        editing.proposeReplacement()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count, 2)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:gold_block")
        XCTAssertEqual(editing.materialModel.mixture, "2 * stone; 1 * dirt")
        XCTAssertEqual(editing.materialModel.filterExpression, "y=0..0")
        await editing.finish()
    }

    private func assertBlocks(_ value: BlockClipboard, material: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value.indices.count, area.volume, file: file, line: line)
        XCTAssertTrue(value.indices.allSatisfy { value.palette[Int($0)].name == material }, file: file, line: line)
    }

    private func configured(_ document: WorldDocument) -> EditingSession {
        let editing = EditingSession(document: document) { _ in }
        editing.exportMaterials = ScenarioFixture.materials
        editing.setApplyImmediately(false)
        editing.select(area)
        editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
        return editing
    }
}

@MainActor private final class ReplacementTestFixture {
    private let input: ScenarioFixture
    var file: URL { input.file }
    init() throws { input = try ScenarioFixture(size: SIMD3(repeating: 8)) }
    func document() async throws -> WorldDocument { try await input.document() }
    func remove() { input.remove() }
}
