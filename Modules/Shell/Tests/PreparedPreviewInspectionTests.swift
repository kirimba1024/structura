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
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),point = BlockPosition(x: 8,y: 1,z: 4)
        let source = try BlockCatalog.resolve("oak_sign[rotation=3,waterlogged=true]")
        let text: NBT = .compound(["messages":.list(type: 8,[.string(#"{"text":"Hello 🌿"}"#),.string(""),.string(""),.string("")]),"color":.string("blue"),"has_glowing_text":.byte(1)])
        let data: NBT = .compound(["id":.string("minecraft:sign"),"x":.int(0),"y":.int(0),"z":.int(0),
            "front_text":text,"back_text":text,"is_waxed":.byte(1),"Custom":.long(99)])
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [source],indices: [0],objects: [.init(position: .zero,data: data)])
        let change = try await editing.document.edit([.init(selection: value.selection(at: point),state: .air,clipboard: value)],label: "Sign",id: UUID())
        await editing.changed(change); await editing.refreshStatus()
        editing.select(value.selection(at: point)); await editing.waitForSelection()
        let original = try await editing.document.readSelection(value.selection(at: point))
        editing.projections.shown = true
        editing.materialModel.replaceIdentifier = "oak_sign"; editing.materialModel.blockIdentifier = "spruce_sign"; editing.materialModel.replaceMatch = .material
        editing.propose(erase: false,replace: true); await editing.previewWork.wait(); await editing.projections.waitUntilIdle()
        let preview = try XCTUnwrap(editing.presentedPreview?.inspection,editing.previewDetail)
        XCTAssertEqual(preview.state(.zero)?.name,"minecraft:spruce_sign")
        XCTAssertEqual(preview.state(.zero)?.properties,source.properties)
        XCTAssertEqual(preview.objects,original.objects)
        XCTAssertEqual(editing.projections.composition?.blockData,1)
        let beforeApply = try await editing.document.readSelection(value.selection(at: point))
        XCTAssertEqual(beforeApply.state(.zero),source); XCTAssertEqual(beforeApply.objects,original.objects)
        editing.apply(); await editing.waitForAction()
        let accepted = try await editing.document.readSelection(value.selection(at: point))
        XCTAssertEqual(accepted.state(.zero),preview.state(.zero)); XCTAssertEqual(accepted.objects,preview.objects)
        editing.undo(); await editing.waitForAction()
        let restored = try await editing.document.readSelection(value.selection(at: point))
        XCTAssertEqual(restored.state(.zero),source); XCTAssertEqual(restored.objects,original.objects)
        await fixture.session.shutdown()
    }

    func testReplacementMixtureNamesAndInspectsTheActualPattern() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),selection = BlockSelection(.init(x: 3,y: 0,z: 3),.init(x: 10,y: 0,z: 3))
        editing.select(selection); await editing.waitForSelection()
        editing.projections.shown = true
        editing.materialModel.replaceIdentifier = "stone"; editing.materialModel.blockIdentifier = "glass"
        editing.materialModel.mixture = "1 * dirt; 1 * gold_block"
        editing.propose(erase: false,replace: true); await editing.previewWork.wait(); await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.preview?.label,"Replace Stone → 1 × Dirt; 1 × Gold Block · Exact state")
        let preview = try XCTUnwrap(editing.presentedPreview?.inspection,editing.previewDetail)
        let names = Set(preview.indices.map { preview.palette[Int($0)].name })
        XCTAssertEqual(names,["minecraft:dirt","minecraft:gold_block"])
        XCTAssertEqual(Set(editing.projections.composition?.materials.map(\.id) ?? []),names)
        editing.cancel(); await editing.previewWork.wait(); await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:stone"])
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testFillAndEveryReplaceModeShowThePreparedMaterialAndRestoreOnCancelUndoAndRedo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 8,y: 0,z: 4),selection = BlockSelection(point,point)
        let bytes = try Data(contentsOf: fixture.file)
        editing.select(selection); await editing.waitForSelection()
        editing.projections.shown = true; await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:stone"])
        for mode in ReplaceMatchMode.allCases {
            editing.materialModel.replaceIdentifier = "stone"
            editing.materialModel.blockIdentifier = "gold_block"
            editing.materialModel.replaceMatch = mode
            for replace in [false,true] {
                editing.propose(erase: false,replace: replace)
                XCTAssertNil(editing.projections.model)
                await editing.previewWork.wait(); await editing.projections.waitUntilIdle()
                XCTAssertNil(editing.previewFailure,editing.previewDetail)
                let prepared = try XCTUnwrap(editing.presentedPreview?.inspection,editing.previewDetail)
                XCTAssertEqual(prepared.state(.zero)?.name,"minecraft:gold_block")
                XCTAssertEqual(editing.inspectionState?.name,"minecraft:gold_block")
                XCTAssertEqual(editing.selectionIdentity?.title,"Block of Gold")
                XCTAssertTrue(editing.selectionIdentity?.detail.hasPrefix("Preview result.") == true)
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:gold_block"])
                XCTAssertEqual(editing.projections.model?.faces,6)
                editing.projections.mode = .sides; await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.sheet?.views.first?.block(x: 0,y: 0),point)
                editing.projections.mode = .model; await editing.projections.waitUntilIdle()
                let original = try await editing.document.readSelection(selection)
                XCTAssertEqual(original.state(.zero)?.name,"minecraft:stone")
                editing.cancel(); await editing.previewWork.wait(); await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:stone"])
                editing.propose(erase: false,replace: replace); await editing.previewWork.wait()
                let label = try XCTUnwrap(editing.preview).label
                if replace { XCTAssertEqual(label,"Replace Stone → Gold Block · \(mode.rawValue)") }
                editing.apply(); await editing.waitForAction(); await editing.previewWork.wait(); await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.statusModel.history.entries.last?.label,label)
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:gold_block"])
                editing.undo(); await editing.waitForAction(); await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:stone"])
                editing.redo(); await editing.waitForAction(); await editing.projections.waitUntilIdle()
                XCTAssertEqual(editing.projections.composition?.materials.map(\.id),["minecraft:gold_block"])
                editing.undo(); await editing.waitForAction(); await editing.projections.waitUntilIdle()
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await fixture.session.shutdown()
    }

    func testCopyAndPasteKeepDifferentHistoryLabelsAndCancelDoesNotAddAnAction() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 5,y: 0,z: 5),extending: false); await editing.waitForSelection()
        editing.copy(.duplicate); await editing.waitForAction(); await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.label,"Duplicate")
        XCTAssertTrue(editing.movePreview(to: .init(x: 8,y: 2,z: 5)))
        editing.apply(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label),["Duplicate"])
        editing.paste(followCursor: false)
        XCTAssertEqual(editing.preview?.label,"Paste")
        XCTAssertTrue(editing.movePreview(to: .init(x: 10,y: 2,z: 5)))
        editing.apply(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label),["Duplicate","Paste"])
        editing.copy(.stamp); await editing.waitForAction()
        XCTAssertEqual(editing.placement.stamp?.label,"Duplicate")
        editing.cancel(); await editing.previewWork.wait()
        XCTAssertEqual(editing.statusModel.message,"Placement stopped")
        XCTAssertEqual(editing.statusModel.history.entries.count,2)
        editing.undo(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.cursor,1)
        editing.redo(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.cursor,2)
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label),["Duplicate","Paste"])
        await fixture.session.shutdown()
    }
}
