import Assets
import DataUI
import Document
import Formats
import Inspection
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SearchWorkspaceTests: XCTestCase {
    func testVisualChoiceKeepsExactKindQueryAndExistingResultsWithoutStartingAnEditOrSearch() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let search = editing.search
        search.kind = .blocks
        search.text = "chest"
        search.find(selection: nil, cells: nil, center: session.camera.position)
        await search.waitUntilIdle()
        let total = search.result?.total
        let query = search.resultQuery
        let searchedArea = search.resultArea
        let generation = search.generation
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        func entry(_ id: String, _ kinds: Set<String>) -> ResourceGuide.Entry {
            .init(id: id, name: id, kinds: kinds, description: "", tags: [], properties: [:])
        }
        search.text = "f2d259bb-9d44-4012-9475-d24746d9a740"
        let text = search.text
        let kinds = search.kinds
        _ = ResourceBrowserSession(materials: editing.exportMaterials, kind: "block")
        XCTAssertEqual(search.text, text)
        XCTAssertEqual(search.kinds, kinds)
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:wither", ["entity", "effect"]), kind: "entity"), editing: editing))
        XCTAssertEqual(search.text, "minecraft:wither")
        XCTAssertEqual(search.kinds, [.creatures])
        XCTAssertEqual(search.target?.kind, .entity)
        XCTAssertEqual(search.target?.id, "minecraft:wither")
        XCTAssertFalse(session.chooseSearchTarget(.resource(entry("minecraft:wither", ["entity", "effect"]), kind: "effect"), editing: editing))
        XCTAssertEqual(search.kinds, [.creatures])
        search.kinds = [.inventory]
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:stone", ["block", "item"]), kind: "block"), editing: editing))
        XCTAssertEqual(search.kinds, [.inventory])
        XCTAssertEqual(search.target?.kind, .item)
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:diamond_sword", ["item"]), kind: "item"), editing: editing))
        XCTAssertEqual(search.kinds, [.inventory])
        search.kinds = [.blocks]
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:diamond_sword", ["item"]), kind: "item"), editing: editing))
        XCTAssertEqual(search.kinds, [.items])
        XCTAssertTrue(session.chooseSearchTarget(.resource(entry("minecraft:item", ["entity"]), kind: "entity"), editing: editing))
        XCTAssertEqual(search.kinds, [.items])
        XCTAssertEqual(search.result?.total, total)
        XCTAssertEqual(search.resultQuery, query)
        XCTAssertEqual(search.resultArea, searchedArea)
        XCTAssertEqual(search.generation, generation)
        XCTAssertFalse(search.running)
        XCTAssertNil(editing.preview)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testMissingSelectionCannotBroadenSearchAndMissingProfilesExplainTheirSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let search = editing.search
        search.kind = .blocks
        search.text = "stone"
        search.inSelection = true
        search.find(selection: BlockSelection(.zero, .init(x: 1, y: 0, z: 1)), cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 4)
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 0)
        XCTAssertEqual(search.result?.searchedColumns, 0)
        XCTAssertTrue(search.status.contains("Select an area or turn off In selection"), search.status)
        search.inSelection = false
        search.kind = .players
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertTrue(search.status.contains("Open a world to search saved player profiles"), search.status)
        XCTAssertEqual(search.result?.total, 0)
        await fixture.session.shutdown()
    }

    func testUnfinishedChunksAreCountedAsSkippedAndCorruptionStillAppearsInIssues() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/search-coverage")) { address in
            if address == ColumnAddress(x: 1, z: 0) { throw WorldError.notGenerated }
            if address == ColumnAddress(x: 2, z: 0) { throw WorldError.invalid("Bad NBT") }
            return DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let issues = IssueLog(directory: nil)
        let search = ObjectSearchSession(document: document)
        search.issues = issues
        search.inSelection = true
        search.kind = .blocks
        search.find(selection: BlockSelection(.zero, .init(x: 47, y: 15, z: 15)), cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.searchedColumns, 1)
        XCTAssertEqual(search.result?.unfinishedColumns, 1)
        XCTAssertEqual(search.result?.unavailableColumns, 1)
        XCTAssertTrue(search.status.contains("1 unfinished chunk skipped · partial coverage"), search.status)
        XCTAssertEqual(issues.issues.count, 1)
        XCTAssertTrue(issues.issues.first?.text.contains("Bad NBT") == true)
    }

    func testSearchNavigationRejectsAnOldResultBeforeMovingTheCamera() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.search.kind = .blocks
        editing.search.text = "chest"
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        let match = try XCTUnwrap(editing.search.chosen)
        editing.search.documentChanged(revision: editing.documentRevision + 1)
        let original = session.camera.position
        await session.goToSearchResult(match, editing: editing)
        XCTAssertEqual(session.camera.position, original)
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        await session.goToSearchResult(try XCTUnwrap(editing.search.chosen), editing: editing)
        XCTAssertNotEqual(session.camera.position, original)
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
