import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class WorkspaceContextTests: XCTestCase {
    func testWikiCanOpenAndCloseBeforeADocumentExists() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let session = fixture.session
        XCTAssertNil(session.editing)
        session.openWiki()
        XCTAssertEqual(session.toolWorkspace, .wiki)
        XCTAssertNil(session.editing)
        session.escapeWorkspace()
        XCTAssertTrue(session.showsScene)
        XCTAssertNil(session.editing)
        await session.shutdown()
    }

    func testIsolationKeepsItsSourceContextThroughSaveReturnAndReopen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        let revision = await editing.document.revision
        let history = await editing.document.history()
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(child === session)
        XCTAssertFalse(copy.document === editing.document)
        XCTAssertEqual(copy.documentBounds, BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        XCTAssertEqual(copy.selection, BlockSelection(.zero, .zero))
        let context = WorkspaceDocumentContext(session: child, editing: copy)
        XCTAssertEqual(context.title, "Structure · Isolated selection.nbt")
        XCTAssertEqual(context.subtitle, "Independent structure · Local coordinates")
        XCTAssertTrue(context.explanation.contains("this structure"))
        XCTAssertTrue(child.workshop.isolationReturnDocument === session)
        copy.perform { document, id in
            try await document.fill(BlockSelection(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await copy.waitForAction()
        XCTAssertTrue(copy.statusModel.isDirty)
        XCTAssertEqual(copy.statusModel.history.entries.count, 1)
        let output = fixture.root.appendingPathComponent("isolated.nbt")
        try await copy.saveAccepted(refreshView: false, destination: output)
        XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:gold_block")
        XCTAssertFalse(copy.isNewStructure)
        XCTAssertFalse(copy.statusModel.isDirty)
        XCTAssertEqual(WorkspaceDocumentContext(session: child, editing: copy).title, "Structure · isolated.nbt")
        XCTAssertEqual(WorkspaceDocumentContext(session: child, editing: copy).subtitle, "Independent structure · Local coordinates")
        child.showWorld()
        XCTAssertEqual(session.documentContextTitle, "Structure · source.nbt")
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertTrue(session.editing === editing)
        let unchangedRevision = await editing.document.revision
        let unchangedHistory = await editing.document.history()
        XCTAssertEqual(unchangedRevision, revision)
        XCTAssertEqual(unchangedHistory, history)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(session.cameraPresentation, camera.value)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        session.open(fixture.file, preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertEqual(session.documentContextTitle, "Structure · source.nbt")
        XCTAssertNil(session.editing?.isolation)
        let reopened = try XCTUnwrap(session.editing)
        let original = try await reopened.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
        XCTAssertEqual(original.value.state(.zero)?.name, "minecraft:chest")
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testEscapeClosesTheCurrentStepAndKeepsIsolateActive() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let source = try XCTUnwrap(session.editing)
        source.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await source.waitForSelection()
        let bytes = try Data(contentsOf: fixture.file)
        let camera = session.cameraPresentation
        let selection = source.selection
        let revision = await source.document.revision
        let history = await source.document.history()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(child === session)
        XCTAssertFalse(copy.document === source.document)
        XCTAssertEqual(copy.selection, BlockSelection(.zero, .zero))
        await copy.waitForSelection()
        child.openDataEditor(tab: .inventory)
        await copy.waitForDataChange()
        XCTAssertEqual(child.dataEditor?.target, .block)
        XCTAssertNotNil(child.dataEditor)
        child.escapeWorkspace()
        await copy.waitForAction()
        XCTAssertTrue(child.showsScene)
        XCTAssertNotNil(copy.isolation)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.openSearch()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(child.toolWorkspace, .search)
        child.escapeWorkspace()
        XCTAssertTrue(child.showsScene)
        XCTAssertEqual(source.selection, selection)
        session.workshop.resume()
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.openMap(.north)
        XCTAssertFalse(child.maps.shown)
        XCTAssertTrue(child.showsScene)
        XCTAssertNotNil(copy.isolation)
        XCTAssertTrue(session.workshop.activeEditor === child)
        copy.retainClipboard(fixture.value)
        child.pasteClipboard()
        copy.setPlacementCoordinate(.x, to: 0)
        XCTAssertNotNil(copy.preview)
        child.escapeWorkspace()
        XCTAssertNil(copy.preview)
        XCTAssertEqual(child.editorMode, .paint)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(child.selectedPointerTool, .paint)
        XCTAssertNotNil(copy.isolation)
        child.escapeWorkspace()
        XCTAssertEqual(child.selectedPointerTool, .select)
        XCTAssertNotNil(copy.isolation)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertNil(copy.selection)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertTrue(session.workshop.editor === child)
        let sourceHistory = await source.document.history()
        let copyHistory = await copy.document.history()
        XCTAssertTrue(sourceHistory.entries.isEmpty)
        XCTAssertTrue(copyHistory.entries.isEmpty)
        let unchangedRevision = await source.document.revision
        XCTAssertEqual(unchangedRevision, revision)
        XCTAssertEqual(sourceHistory, history)
        XCTAssertEqual(source.selection, selection)
        XCTAssertFalse(source.statusModel.isDirty)
        XCTAssertEqual(session.cameraPresentation, camera)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testOpeningForEditingRequiresExplicitPlacementToCreateAGhostInTheSourceDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let source = try XCTUnwrap(session.editing)
        let revision = await source.document.revision
        let history = await source.document.history()
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        try await session.workshop.openForEditing(fixture.file)
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(child === session)
        XCTAssertFalse(copy.document === source.document)
        XCTAssertEqual(child.documentContextTitle, "Structure · source.nbt")
        XCTAssertFalse(copy.isNewStructure)
        XCTAssertNil(copy.preview)
        XCTAssertNil(source.preview)
        XCTAssertNil(source.virtualStructure)
        XCTAssertFalse(source.placement.followsCursor)
        XCTAssertEqual(child.editorMode, .select)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(child.selectedPointerTool, .select)
        let unchangedHistory = await source.document.history()
        XCTAssertTrue(unchangedHistory.entries.isEmpty)
        XCTAssertEqual(unchangedHistory, history)
        try await session.workshop.placeInDocument()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(source.isStamping)
        XCTAssertEqual(source.paintClipboard?.size, fixture.value.size)
        XCTAssertNil(source.preview)
        let pending = await source.document.history()
        let unchangedRevision = await source.document.revision
        XCTAssertTrue(pending.entries.isEmpty)
        XCTAssertEqual(pending, history)
        XCTAssertEqual(unchangedRevision, revision)
        XCTAssertFalse(source.statusModel.isDirty)
        XCTAssertEqual(session.cameraPresentation, camera.value)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }
}
