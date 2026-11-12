import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class WaterPlacementWorkflowTests: XCTestCase {
    func testFoliageCleanupShowsWaterInItsExactPreviewAndKeepsOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 10, y: 1, z: 2)
        let water = try BlockCatalog.resolve("water")
        for name in ["kelp", "mangrove_leaves[waterlogged=true]"] {
            let source = try BlockCatalog.resolve(name)
            _ = try await editing.document.fill(BlockSelection(point, point), with: source, id: UUID())
            editing.select(BlockSelection(point, point))
            editing.removeFoliage()
            await editing.waitForAction()
            await editing.previewWork.wait()
            let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
            XCTAssertEqual(prepared.command.changedBlocks, 1)
            XCTAssertEqual(prepared.command.pages.first?.after.page.state(10, 1, 2), water)
            let before = try await editing.document.column(point.column)
            XCTAssertEqual(before?.sections[0]?.state(10, 1, 2), source)
            let previous = await editing.document.history()
            editing.apply()
            await editing.waitForAction()
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, previous.entries.count + 1)
            XCTAssertEqual(history.entries.last?.commandID, prepared.command.identifier)
            let cleared = try await editing.document.column(point.column)
            XCTAssertEqual(cleared?.sections[0]?.state(10, 1, 2), water)
            editing.undo()
            await editing.waitForAction()
            let restored = try await editing.document.column(point.column)
            XCTAssertEqual(restored?.sections[0]?.state(10, 1, 2), source)
        }
        await fixture.session.shutdown()
    }

    func testUnderwaterPaintMixtureAndEraseUseTheExactPreviewAndOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let first = BlockPosition(x: 9, y: 1, z: 2)
        let last = BlockPosition(x: 10, y: 1, z: 2)
        let water = try BlockCatalog.resolve("water")
        let file = try Data(contentsOf: fixture.file)
        _ = try await editing.document.fill(BlockSelection(first, last), with: water, id: UUID())
        await editing.refreshStatus()
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.brushModel.applyImmediately = false
        for (identifier, mixture, spansTwo, expectedWet) in [
            ("oak_stairs", "", false, true),
            ("oak_slab[waterlogged=false]", "", false, false),
            ("oak_stairs", "oak_stairs; oak_stairs[waterlogged=false]", true, true),
        ] {
            editing.chooseMaterial(identifier)
            editing.materialModel.mixture = mixture
            editing.materialModel.gradient = "X"
            editing.hoverBrush(at: first, surface: .init(normal: .up))
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let shown = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
            XCTAssertEqual(shown.command.pages.first?.after.page.state(9, 1, 2).properties["waterlogged"], expectedWet ? "true" : "false")
            editing.beginStroke(fixture.ray(9.5))
            await editing.waitForStroke()
            if spansTwo {
                editing.sampleStroke(fixture.ray(10.5))
                await editing.waitForStroke()
            }
            editing.releaseStroke()
            await editing.previewWork.wait()
            let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
            editing.apply()
            await editing.waitForAction()
            let column = try await editing.document.column(first.column)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 2)
            XCTAssertEqual(history.entries.last?.commandID, prepared.command.identifier)
            XCTAssertEqual(column?.sections[0]?.state(9, 1, 2).properties["waterlogged"], expectedWet ? "true" : "false")
            if spansTwo { XCTAssertEqual(column?.sections[0]?.state(10, 1, 2).properties["waterlogged"], "false") }
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(first.column)
            XCTAssertEqual(undone?.sections[0]?.state(9, 1, 2), water)
            XCTAssertEqual(undone?.sections[0]?.state(10, 1, 2), water)
            editing.redo()
            await editing.waitForAction()
            let redone = try await editing.document.column(first.column)
            XCTAssertEqual(redone?.sections[0], column?.sections[0])
            editing.undo()
            await editing.waitForAction()
        }
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        let fence = try BlockCatalog.resolve("oak_fence[waterlogged=true]")
        _ = try await editing.document.fill(BlockSelection(first, first), with: fence, id: UUID())
        await editing.refreshStatus()
        editing.materialModel.mixture = ""
        editing.choosePointerTool(.erase)
        XCTAssertEqual(editing.brushModel.pointerTool, .erase)
        editing.hoverBrush(at: first)
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        let shown = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
        XCTAssertEqual(shown.command.pages.first?.after.page.state(9, 1, 2), water)
        editing.beginStroke(fixture.ray(9.5))
        editing.releaseStroke(fixture.ray(9.5))
        await editing.waitForStroke()
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        let erased = try await editing.document.column(first.column)
        XCTAssertEqual(erased?.sections[0]?.state(9, 1, 2), water)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(first.column)
        XCTAssertEqual(restored?.sections[0]?.state(9, 1, 2), fence)
        XCTAssertEqual(try Data(contentsOf: fixture.file), file)
        await fixture.session.shutdown()
    }
}
