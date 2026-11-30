import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SemanticOperationOwnershipTests: XCTestCase {
    func testWikiKeepsThePinnedCopyAndReturnsToPaintInBothDocuments() async throws {
        for isolated in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let root = fixture.session
            let original = try XCTUnwrap(root.editing)
            original.select(.init(.init(x: 5, y: 1, z: 5), .init(x: 5, y: 1, z: 5)))
            if isolated {
                root.isolateSelection()
                await root.workshop.waitUntilReady()
            }
            let session = root.workshop.activeEditor ?? root
            let editing = try XCTUnwrap(session.editing)
            session.copySelection()
            await editing.waitForAction()
            session.pasteClipboard()
            editing.setPlacementCoordinate(.x, to: 3)
            editing.setPlacementCoordinate(.y, to: 1)
            editing.setPlacementCoordinate(.z, to: 1)
            await editing.previewWork.wait()
            let plan = try XCTUnwrap(editing.preview?.placement)
            let camera = session.cameraPresentation
            let before = await editing.document.snapshot()
            XCTAssertTrue(editing.placement.pinnedCopy)
            session.openWiki()
            XCTAssertEqual(session.toolWorkspace, .wiki)
            XCTAssertEqual(editing.preview?.placement?.origin, plan.origin)
            XCTAssertTrue(editing.placement.pinnedCopy)
            session.closeToolControls()
            XCTAssertTrue(session.showsScene)
            XCTAssertEqual(session.selectedPointerTool, .paint)
            XCTAssertEqual(session.cameraPresentation, camera)
            XCTAssertEqual(editing.preview?.placement?.origin, plan.origin)
            XCTAssertTrue(editing.placement.pinnedCopy)
            EditorCommand.apply.perform(in: session)
            await editing.waitForAction()
            let placed = await editing.document.snapshot()
            XCTAssertNotEqual(placed.stateDigest, before.stateDigest)
            XCTAssertEqual(editing.statusModel.history.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            let undone = await editing.document.snapshot()
            XCTAssertEqual(undone.stateDigest, before.stateDigest)
            await root.shutdown()
        }
    }

    func testClipboardAndPaintOptionsKeepTheirOwnCopiesUntilAnExplicitPaste() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6)))
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        let brush = try XCTUnwrap(editing.paintClipboard)
        let brushOptions = editing.placement.options
        let brushSpacing = editing.placement.spacing
        session.choosePointerTool(.select)
        editing.select(.init(.init(x: 5, y: 1, z: 5), .init(x: 6, y: 1, z: 5)))
        session.copySelection()
        await editing.waitForAction()
        let copied = try XCTUnwrap(editing.clipboard)
        session.clearSelection()
        session.openPasteOptions(for: .clipboard)
        XCTAssertTrue(session.pasteOptionsShown)
        XCTAssertEqual(session.pasteOptionsSource, .clipboard)
        var clipboardInput = editing.pasteOptionsInput(for: .clipboard)
        clipboardInput.options.includeAir = false
        clipboardInput.options.copies = 2
        clipboardInput.options.step = SIMD3(3, 0, 0)
        clipboardInput.creatures = false
        clipboardInput.spacing = 3
        clipboardInput.transforms = [.init(axis: .y, mirror: false)]
        try editing.preparePasteOptions(clipboardInput, target: editing.pasteOptionsTarget(for: .clipboard))
        await editing.waitForAction()
        XCTAssertEqual(editing.paintClipboard?.size, brush.size)
        XCTAssertEqual(editing.paintClipboard?.objects, brush.objects)
        XCTAssertEqual(editing.paintClipboard?.entities, brush.entities)
        XCTAssertEqual(editing.placement.options, brushOptions)
        XCTAssertEqual(editing.placement.spacing, brushSpacing)
        XCTAssertEqual(editing.clipboard?.size, copied.size)
        XCTAssertEqual(editing.clipboard?.objects, copied.objects)
        XCTAssertEqual(editing.clipboard?.entities, copied.entities)
        let accepted = editing.pasteOptions
        session.pasteOptionsShown = false
        session.choosePointerTool(.paint)
        session.openPasteOptions(for: .placement)
        var paintInput = editing.pasteOptionsInput(for: .placement)
        XCTAssertEqual(paintInput.options.includeAir, brushOptions.includeAir)
        paintInput.spacing = 4
        paintInput.creatures = false
        try editing.preparePasteOptions(paintInput, target: editing.pasteOptionsTarget(for: .placement))
        await editing.waitForAction()
        XCTAssertEqual(editing.placement.spacing, 4)
        XCTAssertEqual(editing.pasteOptions, accepted)
        session.pasteOptionsShown = false
        let before = await editing.document.snapshot()
        session.pasteClipboard()
        await editing.previewWork.wait()
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(plan.repeatCount, 2)
        XCTAssertEqual(plan.step, SIMD3(3, 0, 0))
        XCTAssertEqual(plan.clipboard.size, SIMD3(1, 1, 2))
        XCTAssertFalse(plan.includeAir)
        XCTAssertFalse(plan.creatures)
        XCTAssertEqual(editing.placement.spacing, 3)
        XCTAssertEqual(editing.clipboard?.size, copied.size)
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(editing.paintClipboard?.size, plan.clipboard.size)
        XCTAssertEqual(editing.paintClipboard?.objects, plan.clipboard.objects)
        XCTAssertEqual(editing.paintClipboard?.entities, plan.clipboard.entities)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot()
        XCTAssertEqual(undone.stateDigest, before.stateDigest)
        await session.shutdown()
    }
}
