import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PasteRepetitionWorkflowTests: XCTestCase {
    func testReadyAirPasteReportsOnlyBlocksClearedByTheFinalResult() async throws {
        let origin = BlockPosition(x: 5, y: 3, z: 6)
        let stone = try BlockCatalog.resolve("stone")
        let dirt = try BlockCatalog.resolve("dirt")
        let columns = MeshColumnsFixture.columns(
            Dictionary(uniqueKeysWithValues: (0..<5).map { (origin + SIMD3($0, 0, 0), $0 == 0 ? dirt : stone) }), around: origin)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/paste-clears")) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let editing = EditingSession(document: document) { _ in }
        editing.setApplyImmediately(false)
        let copy = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 1, 1), palette: [stone, .air], indices: [0, BlockClipboard.omitted, 1, 1], objects: [])
        let plan = PlacementPlan(clipboard: copy, origin: origin).repeating(2, step: SIMD3(2, 0, 0))
        editing.replacePreview(.placement(plan), accepting: nil)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.scenePreviewFeedback, "Clears 2 blocks")
        let before = try await document.readSelection(plan.extent)
        XCTAssertEqual(before.state(.init(x: 3, y: 0, z: 0)), stone)

        var filtered = plan
        filtered.predicate = .name(dirt.name)
        editing.replacePreview(.placement(filtered), accepting: nil)
        XCTAssertNil(editing.scenePreviewFeedback)
        await editing.previewWork.wait()
        XCTAssertEqual(editing.presentedPreview?.edit?.clearedBlockCount, 0)
        XCTAssertNil(editing.scenePreviewFeedback)
        editing.cancel()

        editing.replacePreview(.placement(plan), accepting: nil)
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.scenePreviewFeedback)
        let after = try await document.readSelection(plan.extent)
        XCTAssertEqual((0..<6).map { after.state(.init(x: $0, y: 0, z: 0)) }, [stone, stone, stone, .air, .air, .air])
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await document.readSelection(plan.extent)
        XCTAssertTrue(restored.hasSameBlocks(as: before))
        await editing.finish()
    }

    func testEveryDirectionInPreviewAndImmediateUsesOneUndoForBlocksAndAutomaticSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 12, y: 4, z: 4)
        let source = BlockSelection(point, point)
        let stone = try BlockCatalog.resolve("stone")
        let seed = try await editing.document.fill(source, with: stone, id: UUID())
        await editing.changed(seed)
        let file = try Data(contentsOf: fixture.file)
        for immediate in [false, true] {
            editing.setApplyImmediately(immediate)
            for direction in BlockDirection.allCases {
                editing.select(source)
                editing.copy()
                await editing.waitForAction()
                try await acceptPasteOptions(.init(includeAir: false, copies: 3, step: direction.vector), for: .clipboard, in: editing)
                let delta = direction.vector &* SIMD3(repeating: 2)
                let target = source.union(BlockSelection(source.lower + delta, source.upper + delta))
                let before = await editing.document.history()
                editing.pasteAtOriginalPosition()
                await editing.previewWork.wait()
                if immediate {
                    editing.confirmPlacement()
                    await editing.waitForAction()
                }
                if !immediate {
                    XCTAssertEqual(editing.selection, source)
                    XCTAssertEqual(editing.preview?.extent, target)
                    XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                    let unaccepted = try await editing.document.readSelection(target)
                    XCTAssertEqual(unaccepted.indices.filter { unaccepted.palette[Int($0)].name == stone.name }.count, 1)
                    editing.apply()
                    await editing.waitForAction()
                }
                XCTAssertEqual(editing.selection, target)
                let accepted = try await editing.document.readSelection(target)
                XCTAssertTrue(accepted.indices.allSatisfy { accepted.palette[Int($0)] == stone })
                let history = await editing.document.history()
                XCTAssertEqual(history.cursor, before.cursor + 1)
                XCTAssertEqual(history.entries.last?.label, "Paste")
                editing.undo()
                await editing.waitForAction()
                XCTAssertEqual(editing.selection, source)
                XCTAssertNil(editing.preview)
                let undone = try await editing.document.readSelection(target)
                XCTAssertEqual(undone.indices.filter { undone.palette[Int($0)] == stone }.count, 1)
                editing.redo()
                await editing.waitForAction()
                XCTAssertEqual(editing.selection, target)
                let redone = try await editing.document.readSelection(target)
                XCTAssertEqual(redone.indices.map { redone.palette[Int($0)] }, accepted.indices.map { accepted.palette[Int($0)] })
                editing.undo()
                await editing.waitForAction()
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), file)
        await fixture.session.shutdown()
    }

    func testSparseLayerKeepsHolesAndRestoresItsMaskWithOneUndoAfterSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = BlockSelection(.init(x: 10, y: 3, z: 3), .init(x: 11, y: 3, z: 4))
        let cells: Set<BlockPosition> = [source.lower, source.upper]
        let stone = try BlockCatalog.resolve("stone")
        let seed = try await editing.document.fill(source, with: stone, id: UUID())
        await editing.changed(seed)
        let dirt = try BlockCatalog.resolve("dirt")
        let holes = BlockSelection(source.lower + SIMD3(0, 1, 0), source.upper + SIMD3(0, 2, 0))
        let backdrop = try await editing.document.fill(holes, with: dirt, id: UUID())
        await editing.changed(backdrop)
        _ = try await editing.document.save()
        await editing.refreshStatus()
        editing.setApplyImmediately(false)
        editing.select(source)
        editing.selectedCells = cells
        editing.copy()
        await editing.waitForAction()
        let clipboard = try XCTUnwrap(editing.clipboard)
        XCTAssertNil(clipboard.state(.init(x: 1, y: 0, z: 0)))
        try await acceptPasteOptions(.init(includeAir: false, copies: 3, step: SIMD3(0, 1, 0)), for: .clipboard, in: editing)
        let target = source.union(BlockSelection(source.lower + SIMD3(0, 2, 0), source.upper + SIMD3(0, 2, 0)))
        editing.pasteAtOriginalPosition()
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, target)
        XCTAssertNil(editing.selectedCells)
        let accepted = try await editing.document.readSelection(target)
        for y in 0...2 {
            XCTAssertEqual(accepted.state(.init(x: 0, y: y, z: 0)), stone)
            XCTAssertEqual(accepted.state(.init(x: 1, y: y, z: 1)), stone)
            XCTAssertEqual(accepted.state(.init(x: 1, y: y, z: 0)), y == 0 ? stone : dirt)
        }
        _ = try await editing.document.save()
        let saved = try Data(contentsOf: fixture.file)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, source)
        XCTAssertEqual(editing.selectedCells, cells)
        let undone = try await editing.document.readSelection(target)
        XCTAssertEqual(undone.state(.init(x: 0, y: 1, z: 0)), dirt)
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        _ = try await editing.document.save()
        let reopened = try StructureFormat.read(fixture.file)
        XCTAssertEqual(reopened.state(.init(x: 10, y: 4, z: 3)), dirt)
        XCTAssertEqual(reopened.state(source.lower), stone)
        await fixture.session.shutdown()
    }

    func test129CopiesKeepTheSourceAtEitherEndAndUndoTheWholeResult() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(272, 8, 8))
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 140, y: 4, z: 4)
        let source = BlockSelection(point, point)
        let stone = try BlockCatalog.resolve("stone")
        let seed = try await editing.document.fill(source, with: stone, id: UUID())
        await editing.changed(seed)
        editing.setApplyImmediately(false)
        for sign in [-1, 1] {
            editing.select(source)
            editing.copy()
            await editing.waitForAction()
            try await acceptPasteOptions(.init(includeAir: false, copies: 129, step: SIMD3(sign, 0, 0)), for: .clipboard, in: editing)
            let end = point + SIMD3(sign * 128, 0, 0)
            let target = source.union(BlockSelection(end, end))
            editing.pasteAtOriginalPosition()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.preview?.extent, target)
            XCTAssertEqual(editing.preview?.placement?.repeatCount, 129)
            XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
            editing.apply()
            await editing.waitForAction()
            XCTAssertEqual(editing.selection, target)
            let accepted = try await editing.document.readSelection(target)
            XCTAssertEqual(accepted.size.x, 129)
            XCTAssertTrue(accepted.indices.allSatisfy { accepted.palette[Int($0)] == stone })
            editing.undo()
            await editing.waitForAction()
            XCTAssertEqual(editing.selection, source)
            let undone = try await editing.document.readSelection(target)
            XCTAssertEqual(undone.indices.filter { undone.palette[Int($0)] == stone }.count, 1)
        }
        await fixture.session.shutdown()
    }
}
