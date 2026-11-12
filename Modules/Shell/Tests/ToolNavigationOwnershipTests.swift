import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class ToolNavigationOwnershipTests: XCTestCase {
    func testChoosingAnotherToolFromFlyDiscardsOnlyTheUnfinishedPaintPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        for (tool, terrain) in [(PointerTool.erase, false), (.select, false), (.paint, true)] {
            session.choosePointerTool(.paint)
            editing.retainClipboard(fixture.value)
            session.pasteClipboard(usingOptions: true)
            XCTAssertNotNil(editing.preview?.placement)
            session.chooseFly()
            XCTAssertTrue(session.isFlying)
            XCTAssertNotNil(editing.preview?.placement)
            session.choosePointerTool(tool, terrain: terrain)
            await editing.previewWork.wait()
            XCTAssertFalse(session.isFlying)
            XCTAssertEqual(session.selectedPointerTool, tool)
            XCTAssertEqual(editing.usesTerrainBrush, terrain)
            XCTAssertNil(editing.preview)
            XCTAssertFalse(editing.placement.followsCursor)
            XCTAssertEqual(editing.clipboard?.indices, fixture.value.indices)
            XCTAssertEqual(editing.clipboard?.entities, fixture.value.entities)
            let status = await editing.document.status()
            XCTAssertEqual(status.revision, 0)
            XCTAssertFalse(status.isDirty)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testReturningToTheSameToolFromFlyKeepsTheExactPreparedPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.retainClipboard(fixture.value)
        session.pasteClipboard(usingOptions: true)
        await editing.previewWork.wait()
        let origin = try XCTUnwrap(editing.preview?.placement?.origin)
        let command = try XCTUnwrap(editing.presentedPreview?.edit?.command.identifier, editing.previewDetail)
        let generation = editing.previewGeneration
        let resource = editing.presentedPreview?.render?.identity
        for _ in 0..<20 {
            session.chooseFly()
            XCTAssertTrue(session.isFlying)
            XCTAssertEqual(editing.previewGeneration, generation)
            XCTAssertEqual(editing.presentedPreview?.edit?.command.identifier, command)
            session.choosePointerTool(.paint)
            XCTAssertFalse(session.isFlying)
            XCTAssertEqual(editing.preview?.placement?.origin, origin)
            XCTAssertEqual(editing.previewGeneration, generation)
            XCTAssertEqual(editing.presentedPreview?.edit?.command.identifier, command)
            XCTAssertEqual(editing.presentedPreview?.render?.identity, resource)
            XCTAssertFalse(editing.placement.followsCursor)
        }
        await session.shutdown()
    }

    func testTwentyMapAndWikiTransitionsKeepTheSceneToolTerrainAndDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let renderer = session.renderer
        let original = try Data(contentsOf: fixture.file)
        for index in 0..<20 {
            let terrain = index.isMultiple(of: 2)
            session.choosePointerTool(.paint, terrain: terrain)
            editing.brushModel.terrainAmount = 2 + index % 3
            let amount = editing.brushModel.terrainAmount
            let operation = editing.brushModel.brushOperation
            session.openMap(.top)
            XCTAssertTrue(session.maps.shown)
            session.toggleMap()
            XCTAssertEqual(session.selectedPointerTool, .paint)
            XCTAssertEqual(editing.usesTerrainBrush, terrain)
            session.openTools(.wiki)
            XCTAssertEqual(session.editorMode, .wiki)
            XCTAssertEqual(session.selectedPointerTool, .select)
            session.showScene(preservingPreview: true)
            XCTAssertEqual(session.selectedPointerTool, .paint)
            XCTAssertEqual(editing.usesTerrainBrush, terrain)
            XCTAssertEqual(editing.brushModel.brushOperation, operation)
            XCTAssertEqual(editing.brushModel.terrainAmount, amount)
            XCTAssertTrue(session.editing === editing)
            XCTAssertTrue(session.renderer === renderer)
        }
        let status = await editing.document.status()
        XCTAssertEqual(status.revision, 0)
        XCTAssertFalse(status.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }
}
