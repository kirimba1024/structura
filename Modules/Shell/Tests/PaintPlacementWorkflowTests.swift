import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class PaintPlacementWorkflowTests: XCTestCase {
    func testWallDripstoneHoverFlipsAcrossTheHorizonWithoutAnEditThenAppliesOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let support = BlockPosition(x: 9, y: 1, z: 2)
        let point = support + SIMD3(1, 0, 0)
        let stone = try BlockCatalog.resolve("stone")
        let anchors = [support, point + BlockDirection.up.vector, point + BlockDirection.down.vector]
        _ = try await editing.document.edit(anchors.map { RegionEdit(selection: BlockSelection($0, $0), state: stone) }, label: "Prepare anchors", id: UUID())
        await editing.refreshStatus()
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.setApplyImmediately(false)
        editing.chooseMaterial("pointed_dripstone")
        let before = await editing.document.history()
        let revision = editing.documentRevision
        var lastRay: BlockRay?
        var lastGhost: BlockState?
        for y in [0.01, -0.01, 0.01] {
            let ray = BlockRay(origin: SIMD3(12.5, 1.5 - 2.5 * y, 2.5), direction: SIMD3(-1, y, 0))
            session.inspection.update(ray, entities: false, placing: true)
            await session.inspection.waitUntilIdle()
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint?.validatedEdits().first)
            let ghost = hint.pattern?.state(at: point) ?? hint.state
            XCTAssertEqual(hint.selection, BlockSelection(point, point))
            XCTAssertEqual(ghost.properties["vertical_direction"], y > 0 ? "down" : "up")
            XCTAssertEqual(editing.documentRevision, revision)
            lastRay = ray
            lastGhost = ghost
        }
        let ray = try XCTUnwrap(lastRay)
        let ghost = try XCTUnwrap(lastGhost)
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        await editing.previewWork.wait()
        let preview = try XCTUnwrap(editing.preview?.validatedEdits().first, editing.previewDetail)
        XCTAssertEqual(preview.pattern?.state(at: point) ?? preview.state, ghost)
        let unchanged = try await editing.document.column(point.column)
        XCTAssertEqual(unchanged?.sections[point.section]?.state(point.x, point.y, point.z), .air)
        editing.apply()
        await editing.waitForAction()
        let applied = try await editing.document.column(point.column)
        let history = await editing.document.history()
        XCTAssertEqual(applied?.sections[point.section]?.state(point.x, point.y, point.z), ghost)
        XCTAssertEqual(history.cursor, before.cursor + 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(point.column)
        XCTAssertEqual(undone?.sections[point.section]?.state(point.x, point.y, point.z), .air)
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.column(point.column)
        XCTAssertEqual(redone?.sections[point.section]?.state(point.x, point.y, point.z), ghost)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testCorrectedPlacementStatesAgreeFromHoverThroughApplyUndoAndRedo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        let floor = BlockPosition(x: 9, y: 1, z: 2)
        let ceiling = BlockPosition(x: 9, y: 3, z: 2)
        let support = ceiling + SIMD3(0, 1, 0)
        _ = try await editing.document.fill(BlockSelection(support, support), with: BlockCatalog.resolve("stone"), id: UUID())
        let soil = floor + SIMD3(0, -1, 0)
        _ = try await editing.document.fill(BlockSelection(soil, soil), with: BlockCatalog.resolve("clay"), id: UUID())
        await editing.refreshStatus()
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.setApplyImmediately(false)
        let floorRay = BlockRay(origin: SIMD3(8.5, 3, 2.5), direction: SIMD3(1, -2, 0))
        let ceilingRay = BlockRay(origin: SIMD3(9.5, 1.5, 2.5), direction: SIMD3(0, 1, 0))
        for (identifier, property, expected, point, ray) in [
            ("player_head", "rotation", "0", floor, floorRay),
            ("big_dripleaf", "facing", "north", floor, floorRay),
            ("decorated_pot", "facing", "north", floor, floorRay),
            ("calibrated_sculk_sensor", "facing", "north", floor, floorRay),
            ("rail", "shape", "north_south", floor, floorRay),
            ("crafter", "orientation", "north_up", floor, floorRay),
            ("pointed_dripstone", "vertical_direction", "down", ceiling, ceilingRay),
            ("rail[shape=ascending_south]", "shape", "ascending_south", floor, floorRay),
        ] {
            editing.chooseMaterial(identifier)
            session.inspection.update(ray, entities: false, placing: true)
            await session.inspection.waitUntilIdle()
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let hint = try XCTUnwrap(
                editing.placement.hint?.validatedEdits().first, identifier + " · " + editing.previewDetail + " · " + editing.statusModel.message)
            let ghost = hint.pattern?.state(at: point) ?? hint.state
            XCTAssertEqual(hint.selection, BlockSelection(point, point), identifier)
            XCTAssertEqual(ghost.properties[property], expected, identifier)
            let before = await editing.document.history()
            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            let preview = try XCTUnwrap(editing.preview?.validatedEdits().first, editing.previewDetail)
            XCTAssertEqual(preview.pattern?.state(at: point) ?? preview.state, ghost, identifier)
            let unchanged = try await editing.document.column(point.column)
            XCTAssertEqual(unchanged?.sections[point.section]?.state(point.x, point.y, point.z), .air)
            XCTAssertTrue(editing.canApplyPreview, identifier + " · " + editing.previewDetail)
            editing.apply()
            await editing.waitForAction()
            let applied = try await editing.document.column(point.column)
            XCTAssertEqual(applied?.sections[point.section]?.state(point.x, point.y, point.z), ghost, identifier)
            let accepted = await editing.document.history()
            XCTAssertEqual(accepted.cursor, before.cursor + 1, identifier)
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(point.column)
            XCTAssertEqual(undone?.sections[point.section]?.state(point.x, point.y, point.z), .air, identifier)
            editing.redo()
            await editing.waitForAction()
            let redone = try await editing.document.column(point.column)
            XCTAssertEqual(redone?.sections[point.section]?.state(point.x, point.y, point.z), ghost, identifier)
            editing.undo()
            await editing.waitForAction()
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }
}
