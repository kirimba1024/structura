import Formats
import Inspection
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SearchWorkspaceTests: XCTestCase {
    func testSearchNavigationRejectsAnOldResultBeforeMovingTheCamera() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.search.kind = .blocks; editing.search.text = "chest"
        editing.search.find(selection: nil,cells: nil,center: session.camera.position)
        await editing.search.waitUntilIdle()
        let match = try XCTUnwrap(editing.search.chosen)
        editing.search.documentChanged(revision: editing.documentRevision+1)
        let original = session.camera.position
        await session.goToSearchResult(match,editing: editing)
        XCTAssertEqual(session.camera.position,original)
        editing.search.find(selection: nil,cells: nil,center: session.camera.position)
        await editing.search.waitUntilIdle()
        await session.goToSearchResult(try XCTUnwrap(editing.search.chosen),editing: editing)
        XCTAssertNotEqual(session.camera.position,original)
        await session.shutdown()
    }

    func testSearchTabAndMenuUseTheExistingSearchAndKeepItsSettingsAndResults() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.search.text = "chest"
        editing.search.kind = .blocks
        editing.search.scope = .wholeWorld
        session.choosePointerTool(.paint)
        session.openSearch()
        XCTAssertEqual(session.toolWorkspace, .search)
        XCTAssertFalse(session.paintCatalogShown)
        XCTAssertEqual(editing.brushModel.pointerTool, .select)
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        let result = try XCTUnwrap(editing.search.result)
        XCTAssertGreaterThan(result.total, 0)
        let search = editing.search
        session.choosePointerTool(.erase)
        WorkspaceCommand.findObjects.perform(in: session)
        XCTAssertEqual(session.toolWorkspace, .search)
        XCTAssertTrue(editing.search === search)
        XCTAssertEqual(editing.search.text, "chest")
        XCTAssertEqual(editing.search.kind, .blocks)
        XCTAssertEqual(editing.search.scope, .wholeWorld)
        XCTAssertEqual(editing.search.result?.total, result.total)
        XCTAssertTrue(ObjectSearchKind.allCases.contains(.inventory))
        XCTAssertTrue(ObjectSearchKind.allCases.contains(.blockData))
        await session.shutdown()
    }

    func testPlayersAreFoundByNameAndUUIDAcrossDimensionsWithoutChangingFiles() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        for query in ["Alex", String(scenario.player.id.prefix(8))] {
            editing.search.kind = .players
            editing.search.text = query
            editing.search.find(selection: nil, cells: nil, center: .zero, playersWorld: scenario.world, dimension: session.dimensionID)
            await editing.search.waitUntilIdle()
            let found = try XCTUnwrap(editing.search.chosen, editing.search.status)
            XCTAssertEqual(found.playerID, scenario.player.id)
            XCTAssertEqual(found.position, scenario.player.position)
            XCTAssertEqual(found.dimension, scenario.player.dimension)
            XCTAssertEqual(found.name, scenario.player.name)
            XCTAssertEqual(editing.search.result?.searchedColumns, 0)
        }
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }
}
