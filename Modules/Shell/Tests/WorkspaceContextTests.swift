import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class WorkspaceContextTests: XCTestCase {
    func testOriginSurvivesSaveAndReturnAndANewOpeningStartsANewContext() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session,source = try XCTUnwrap(session.editing)
        source.choose(.init(x: 5,y: 1,z: 5),extending: false); await source.waitForSelection()
        session.isolateSelection(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        let origin = try XCTUnwrap(child.structureProvenance)
        XCTAssertEqual(origin.document,"source.nbt")
        XCTAssertEqual(origin.target,"Chest")
        XCTAssertEqual(origin.position,"Source origin 5, 1, 5")
        XCTAssertTrue(origin.isolated)
        XCTAssertEqual(child.documentContextTitle,"source.nbt › Isolated copy")
        let saved = fixture.root.appendingPathComponent("saved-copy.nbt")
        try await copy.saveAccepted(destination: saved)
        XCTAssertEqual(child.structureProvenance,origin)
        XCTAssertEqual(child.documentName,"saved-copy.nbt")
        child.showWorld(); session.openStructure()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertEqual(child.structureProvenance,origin)
        child.open(saved,preparedMaterials: source.exportMaterials); await child.waitForOpening()
        XCTAssertNil(child.structureProvenance)
        XCTAssertEqual(child.documentContextTitle,"Structure · saved-copy.nbt")
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        let history = await source.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testEscapeClosesTheCurrentStepBeforeReturningFromTheCopy() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,source = try XCTUnwrap(session.editing)
        source.choose(.init(x: 5,y: 1,z: 5),extending: false); await source.waitForSelection()
        session.isolateSelection(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        child.openDataEditor(tab: .inventory)
        XCTAssertNotNil(child.dataEditor)
        child.escapeWorkspace()
        await copy.waitForAction()
        XCTAssertTrue(child.showsScene); XCTAssertTrue(session.workshop.activeEditor === child)
        child.openSearch(); child.escapeWorkspace()
        XCTAssertTrue(child.showsScene); XCTAssertTrue(session.workshop.activeEditor === child)
        child.openMap(.north); child.escapeWorkspace()
        XCTAssertTrue(child.showsScene); XCTAssertTrue(session.workshop.activeEditor === child)
        copy.retainClipboard(fixture.value)
        child.pasteClipboard()
        XCTAssertNotNil(copy.preview)
        child.escapeWorkspace()
        XCTAssertNil(copy.preview); XCTAssertEqual(child.editorMode,.paint)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertEqual(child.editorMode,.select); XCTAssertTrue(session.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        let sourceHistory = await source.document.history(),copyHistory = await copy.document.history()
        XCTAssertTrue(sourceHistory.entries.isEmpty); XCTAssertTrue(copyHistory.entries.isEmpty)
        await session.shutdown()
    }

    func testOpeningForEditingRequiresExplicitPlacementToCreateAGhostInTheSourceDocument() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session,source = try XCTUnwrap(session.editing)
        try await session.workshop.openForEditing(fixture.file)
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        XCTAssertNil(child.structureProvenance)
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
