import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class WorkspaceContextTests: XCTestCase {
    func testIsolationKeepsItsSourceContextThroughSaveReturnAndReopen() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.waitForSelection()
        session.isolateSelection(); await editing.isolationWork.wait()
        let context = WorkspaceDocumentContext(session: session,editing: editing)
        XCTAssertEqual(context.title,"Structure · source.nbt")
        XCTAssertEqual(context.subtitle,"Isolated selection · Same document")
        XCTAssertTrue(context.explanation.contains("this structure"))
        session.showWorld()
        XCTAssertEqual(session.documentContextTitle,"Structure · source.nbt")
        XCTAssertNil(session.workshop.editor)
        XCTAssertTrue(session.editing === editing)
        session.open(fixture.file,preparedMaterials: editing.exportMaterials); await session.waitForOpening()
        XCTAssertEqual(session.documentContextTitle,"Structure · source.nbt")
        XCTAssertNil(session.editing?.isolation)
        await session.shutdown()
    }

    func testEscapeClosesTheCurrentStepBeforeLeavingIsolation() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,source = try XCTUnwrap(session.editing)
        source.choose(.init(x: 5,y: 1,z: 5),extending: false); await source.waitForSelection()
        session.isolateSelection(); await source.isolationWork.wait()
        let child = session,copy = try XCTUnwrap(child.editing)
        child.openDataEditor(tab: .inventory)
        XCTAssertNotNil(child.dataEditor)
        child.escapeWorkspace()
        await copy.waitForAction()
        XCTAssertTrue(child.showsScene); XCTAssertNotNil(copy.isolation)
        child.openSearch(); child.escapeWorkspace()
        XCTAssertTrue(child.showsScene); XCTAssertNotNil(copy.isolation)
        child.openMap(.north); child.escapeWorkspace()
        XCTAssertTrue(child.showsScene); XCTAssertNotNil(copy.isolation)
        copy.retainClipboard(fixture.value)
        child.pasteClipboard()
        XCTAssertNotNil(copy.preview)
        child.escapeWorkspace()
        XCTAssertNil(copy.preview); XCTAssertEqual(child.editorMode,.paint)
        XCTAssertNotNil(copy.isolation)
        child.escapeWorkspace()
        XCTAssertEqual(child.editorMode,.select); XCTAssertNotNil(copy.isolation)
        child.escapeWorkspace()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(session.workshop.editor)
        let sourceHistory = await source.document.history(),copyHistory = await copy.document.history()
        XCTAssertTrue(sourceHistory.entries.isEmpty); XCTAssertTrue(copyHistory.entries.isEmpty)
        await session.shutdown()
    }

    func testIsolatedExplicitStructureReturnsToItsOwnDocumentBeforeTheWorld() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        try await root.workshop.create(fixture.value,to: fixture.root.appendingPathComponent("explicit.nbt"),newStructure: true)
        let child = try XCTUnwrap(root.workshop.activeEditor),editing = try XCTUnwrap(child.editing)
        editing.select(BlockSelection(.zero,.zero))
        child.isolateSelection(); await editing.isolationWork.wait()
        XCTAssertEqual(child.returnDocumentTitle,"Return to explicit.nbt")
        child.showWorld()
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(child.returnDocumentTitle,"Return to source.nbt")
        child.showWorld()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.workshop.editor === child)
        await root.shutdown()
    }

    func testOpeningForEditingRequiresExplicitPlacementToCreateAGhostInTheSourceDocument() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session,source = try XCTUnwrap(session.editing)
        try await session.workshop.openForEditing(fixture.file)
        let child = session,copy = try XCTUnwrap(child.editing)
        XCTAssertEqual(child.documentContextTitle,"Structure · source.nbt")
        XCTAssertFalse(copy.isNewStructure)
        XCTAssertNil(copy.preview); XCTAssertNil(source.preview)
        XCTAssertNil(source.virtualStructure)
        XCTAssertFalse(source.placement.followsCursor)
        XCTAssertEqual(child.editorMode,.select)
        let history = await source.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        try await session.workshop.placeInDocument()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(source.placement.followsCursor)
        XCTAssertNotNil(source.preview)
        let pending = await source.document.history()
        XCTAssertTrue(pending.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }
}
