import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ExtrusionWorkflowTests: XCTestCase {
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
                editing.brushModel.extrudeDirection = direction
                editing.brushModel.extrudeDistance = 2
                let target = try XCTUnwrap(editing.extrusionTarget)
                let before = await editing.document.history()
                editing.proposeExtrude()
                await editing.waitForAction()
                await editing.previewWork.wait()
                if !immediate {
                    XCTAssertEqual(editing.selection, source)
                    XCTAssertEqual(editing.preview?.selection, target)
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
                XCTAssertEqual(history.entries.last?.label, "Extend layer")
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
        _ = try await editing.document.save()
        await editing.refreshStatus()
        editing.setApplyImmediately(false)
        editing.select(source)
        editing.selectedCells = cells
        editing.brushModel.extrudeDirection = .up
        editing.brushModel.extrudeDistance = 2
        let target = try XCTUnwrap(editing.extrusionTarget)
        editing.proposeExtrude()
        await editing.waitForAction()
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, target)
        XCTAssertNil(editing.selectedCells)
        let accepted = try await editing.document.readSelection(target)
        for y in 0...2 {
            XCTAssertEqual(accepted.state(.init(x: 0, y: y, z: 0)), stone)
            XCTAssertEqual(accepted.state(.init(x: 1, y: y, z: 1)), stone)
            XCTAssertEqual(accepted.state(.init(x: 1, y: y, z: 0)), y == 0 ? stone : .air)
        }
        _ = try await editing.document.save()
        let saved = try Data(contentsOf: fixture.file)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, source)
        XCTAssertEqual(editing.selectedCells, cells)
        let undone = try await editing.document.readSelection(target)
        XCTAssertEqual(undone.state(.init(x: 0, y: 1, z: 0)), .air)
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        _ = try await editing.document.save()
        let reopened = try StructureFormat.read(fixture.file)
        XCTAssertEqual(reopened.state(.init(x: 10, y: 4, z: 3)), .air)
        XCTAssertEqual(reopened.state(source.lower), stone)
        await fixture.session.shutdown()
    }

    func testOpeningInfersAThinDirectionWithoutChangingTheSelectionOrOtherToolAxis() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = BlockSelection(.init(x: 8, y: 1, z: 2), .init(x: 8, y: 3, z: 4))
        editing.select(source)
        editing.transformAxis = .z
        editing.brushModel.extrudeDirection = .up
        session.openTools(.extrusion)
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.canPickScene)
        XCTAssertEqual(session.selectedPointerTool, .select)
        XCTAssertNotNil(editing.overlay)
        XCTAssertEqual(editing.selection, source)
        XCTAssertEqual(editing.brushModel.extrudeDirection, .east)
        XCTAssertEqual(editing.transformAxis, .z)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        session.closeTools()
        XCTAssertEqual(editing.selection, source)
        await session.shutdown()
    }
}
