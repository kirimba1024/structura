import Analysis
import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PreparedPreviewInspectionTests: XCTestCase {
    func testMaterialPreviewKeepsSignNBTAndShowsItsNewStateWithoutChangingTheOriginal() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 8, y: 1, z: 4)
        let source = try BlockCatalog.resolve("oak_sign[rotation=3,waterlogged=true]")
        let text: NBT = .compound([
            "messages": .list(type: 8, [.string(#"{"text":"Hello 🌿"}"#), .string(""), .string(""), .string("")]), "color": .string("blue"),
            "has_glowing_text": .byte(1),
        ])
        let data: NBT = .compound([
            "id": .string("minecraft:sign"), "x": .int(0), "y": .int(0), "z": .int(0),
            "front_text": text, "back_text": text, "is_waxed": .byte(1), "Custom": .long(99),
        ])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [source], indices: [0], objects: [.init(position: .zero, data: data)])
        let change = try await editing.document.edit([.init(selection: value.selection(at: point), pasting: value)], label: "Sign", id: UUID())
        await editing.changed(change)
        await editing.refreshStatus()
        editing.select(value.selection(at: point))
        await editing.waitForSelection()
        let original = try await editing.document.readSelection(value.selection(at: point))
        editing.projections.shown = true
        editing.materialModel.replaceIdentifier = "oak_sign"
        editing.materialModel.replacement.blockIdentifier = "spruce_sign"
        editing.materialModel.replaceMatch = .material
        editing.propose(erase: false, replace: true)
        await editing.previewWork.wait()
        await editing.projections.waitUntilIdle()
        let preview = try XCTUnwrap(editing.presentedPreview?.inspection, editing.previewDetail)
        XCTAssertEqual(preview.state(.zero)?.name, "minecraft:spruce_sign")
        XCTAssertEqual(preview.state(.zero)?.properties, source.properties)
        XCTAssertEqual(preview.objects, original.objects)
        XCTAssertEqual(editing.projections.composition?.blockData, 1)
        let beforeApply = try await editing.document.readSelection(value.selection(at: point))
        XCTAssertEqual(beforeApply.state(.zero), source)
        XCTAssertEqual(beforeApply.objects, original.objects)
        editing.apply()
        await editing.waitForAction()
        let accepted = try await editing.document.readSelection(value.selection(at: point))
        XCTAssertEqual(accepted.state(.zero), preview.state(.zero))
        XCTAssertEqual(accepted.objects, preview.objects)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(value.selection(at: point))
        XCTAssertEqual(restored.state(.zero), source)
        XCTAssertEqual(restored.objects, original.objects)
        await fixture.session.shutdown()
    }

    func testReplacementMixtureNamesAndInspectsTheActualPattern() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let selection = BlockSelection(.init(x: 3, y: 0, z: 3), .init(x: 10, y: 0, z: 3))
        editing.select(selection)
        await editing.waitForSelection()
        editing.projections.shown = true
        editing.materialModel.replaceIdentifier = "stone"
        editing.materialModel.replacement.blockIdentifier = "glass"
        editing.materialModel.replacement.mixture = "1 * dirt; 1 * gold_block"
        editing.materialModel.replaceMatch = .exactState
        editing.propose(erase: false, replace: true)
        await editing.previewWork.wait()
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.preview?.label, "Replace Stone → 1 × Dirt; 1 × Gold Block · Exact state")
        let preview = try XCTUnwrap(editing.presentedPreview?.inspection, editing.previewDetail)
        let names = Set(preview.indices.map { preview.palette[Int($0)].name })
        XCTAssertEqual(names, ["minecraft:dirt", "minecraft:gold_block"])
        XCTAssertEqual(Set(editing.projections.composition?.materials.map(\.id) ?? []), names)
        editing.cancel()
        await editing.previewWork.wait()
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:stone"])
        let unchanged = await editing.document.history()
        XCTAssertTrue(unchanged.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testFillAndEveryReplaceModeShowThePreparedMaterialAndRestoreOnCancelUndoAndRedo() async throws {
        try await checkFillAndEveryReplaceMode()
    }

    private func checkFillAndEveryReplaceMode() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 8, y: 0, z: 4)
        let selection = BlockSelection(point, point)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(selection)
        await editing.waitForSelection()
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:stone"])
        for mode in ReplaceMatchMode.allCases {
            editing.materialModel.replaceIdentifier = "stone"
            editing.materialModel.replacement.blockIdentifier = "gold_block"
            editing.materialModel.blockIdentifier = "gold_block"
            editing.materialModel.replaceMatch = mode
            for replace in [false, true] {
                editing.propose(erase: false, replace: replace)
                XCTAssertNil(editing.projections.model)
                await editing.previewWork.wait()
                await editing.projections.waitUntilIdle()
                XCTAssertNil(editing.previewFailure, editing.previewDetail)
                let prepared = AsyncTestCheckpoint(try XCTUnwrap(editing.presentedPreview?.inspection, editing.previewDetail))
                XCTAssertEqual(prepared.value.state(.zero)?.name, "minecraft:gold_block")
                XCTAssertEqual(editing.inspectionState?.name, "minecraft:gold_block")
                XCTAssertEqual(editing.selectionIdentity?.title, "Block of Gold")
                XCTAssertTrue(editing.selectionIdentity?.detail.hasPrefix("Preview result.") == true)
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:gold_block"])
                XCTAssertEqual(editing.projections.model?.faces, 6)
                editing.projections.mode = .sides
                await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.sheet?.views.first?.block(x: 0, y: 0), point)
                editing.projections.mode = .model
                await editing.projections.waitUntilIdle()
                let original = AsyncTestCheckpoint(try await editing.document.readSelection(selection))
                XCTAssertEqual(original.value.state(.zero)?.name, "minecraft:stone")
                editing.cancel()
                await editing.previewWork.wait()
                await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:stone"])
                editing.propose(erase: false, replace: replace)
                await editing.previewWork.wait()
                let label = try XCTUnwrap(editing.preview).label
                if replace { XCTAssertEqual(label, "Replace Stone → Gold Block · \(mode.rawValue)") }
                editing.apply()
                await editing.waitForAction()
                await editing.previewWork.wait()
                await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.statusModel.history.entries.last?.label, label)
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:gold_block"])
                editing.undo()
                await editing.waitForAction()
                await editing.previewWork.wait()
                await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.preview?.label, label)
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:gold_block"])
                let undone = AsyncTestCheckpoint(try await editing.document.readSelection(selection))
                XCTAssertEqual(undone.value.state(.zero)?.name, "minecraft:stone")
                editing.redo()
                await editing.waitForAction()
                await editing.previewWork.wait()
                await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:gold_block"])
                let redone = AsyncTestCheckpoint(try await editing.document.readSelection(selection))
                XCTAssertEqual(redone.value.state(.zero)?.name, "minecraft:gold_block")
                editing.undo()
                await editing.waitForAction()
                await editing.previewWork.wait()
                editing.cancel()
                await editing.previewWork.wait()
                await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id), ["minecraft:stone"])
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await fixture.session.shutdown()
    }

    func testCopyAndPasteKeepDifferentContentLabelsAndCancelDoesNotChangeTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 5, y: 0, z: 5), extending: false)
        await editing.waitForSelection()
        editing.copy(.duplicate)
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)
        editing.setPlacementCoordinate(.x, to: 8)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.label, "Duplicate")
        XCTAssertTrue(editing.movePreview(to: .init(x: 8, y: 2, z: 5)))
        editing.apply()
        await editing.waitForAction()
        let duplicated = await editing.document.history()
        XCTAssertEqual(duplicated.entries.map(\.label), ["Duplicate"])
        editing.paste(followCursor: false)
        XCTAssertEqual(editing.preview?.label, "Paste")
        XCTAssertTrue(editing.movePreview(to: .init(x: 10, y: 2, z: 5)))
        editing.apply()
        await editing.waitForAction()
        let pasted = await editing.document.history()
        XCTAssertEqual(pasted.entries.map(\.label), ["Duplicate", "Paste"])
        let paste = try XCTUnwrap(editing.statusModel.history.entries.first { $0.label == "Paste" && editing.editHistory.worldCommand($0) != nil })
        editing.copy(.duplicate)
        await editing.waitForAction()
        XCTAssertEqual(editing.placement.stamp?.label, "Duplicate")
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.statusModel.message, editing.structureStampHint)
        XCTAssertTrue(editing.isStamping)
        let cancelled = await editing.document.history()
        XCTAssertEqual(cancelled, pasted)
        editing.restoreHistory(to: paste.index - 1)
        await editing.waitForAction()
        let undone = await editing.document.history()
        XCTAssertEqual(undone.cursor, 1)
        editing.restoreHistory(to: paste.index)
        await editing.waitForAction()
        let redone = await editing.document.history()
        XCTAssertEqual(redone.cursor, 2)
        XCTAssertEqual(redone.entries.map(\.label), ["Duplicate", "Paste"])
        await fixture.session.shutdown()
    }
}
