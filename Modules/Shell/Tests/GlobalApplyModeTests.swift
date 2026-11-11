import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class GlobalApplyModeTests: XCTestCase {
    func testModePersistsAcrossToolsDocumentsAndReopeningStructures() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        XCTAssertFalse(editing.brushModel.applyImmediately)
        session.setApplyImmediately(true)
        for tool in [PointerTool.paint, .erase, .select] {
            session.choosePointerTool(tool)
            XCTAssertTrue(editing.brushModel.applyImmediately)
        }
        let materials = try XCTUnwrap(editing.exportMaterials)
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertTrue(try XCTUnwrap(session.editing).brushModel.applyImmediately)
        let suite = "Structura.GlobalApplyModeTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = WorkspacePreferences(defaults: defaults)
        let first = EditingSession(document: editing.document, preferences: preferences) { _ in }
        let second = EditingSession(document: editing.document, preferences: preferences) { _ in }
        first.setApplyImmediately(true)
        XCTAssertTrue(second.brushModel.applyImmediately)
        XCTAssertTrue(WorkspacePreferences(defaults: defaults).applyMode.immediate)
        second.setApplyImmediately(false)
        XCTAssertFalse(first.brushModel.applyImmediately)
        XCTAssertFalse(WorkspacePreferences(defaults: defaults).applyMode.immediate)
        await session.shutdown()
    }

    func testPendingPreviewInAnotherRoomCannotBeHiddenByGlobalMode() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        original.select(BlockSelection(.zero, .init(x: 2, y: 1, z: 2)))
        await original.waitForSelection()
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let local = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.preferences === root.preferences)
        child.setApplyImmediately(false)
        local.select(BlockSelection(.zero, .zero))
        local.deleteSelection()
        await local.waitForAction()
        XCTAssertNotNil(local.preview)
        root.setApplyImmediately(true)
        XCTAssertFalse(original.brushModel.applyImmediately)
        XCTAssertFalse(local.brushModel.applyImmediately)
        XCTAssertNotNil(root.applyModeDisabledReason)
        local.cancel()
        await local.waitForAction()
        XCTAssertNil(child.applyModeDisabledReason)
        child.setApplyImmediately(true)
        XCTAssertTrue(original.brushModel.applyImmediately)
        XCTAssertTrue(local.brushModel.applyImmediately)
        await root.shutdown()
    }

    func testPreviewApplyAndImmediateRemainInMemoryUntilExplicitSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let disk = try Data(contentsOf: fixture.file)
        let original = await editing.document.snapshot().stateDigest
        let selection = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 1, y: 0, z: 1))
        session.setApplyImmediately(false)
        editing.select(selection)
        editing.deleteSelection()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        let pending = await editing.document.snapshot().stateDigest
        XCTAssertEqual(pending, original)
        editing.apply()
        await editing.waitForAction()
        let applied = await editing.document.snapshot().stateDigest
        XCTAssertNotEqual(applied, original)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, original)
        if editing.preview != nil { editing.cancel() }
        session.setApplyImmediately(true)
        XCTAssertTrue(editing.brushModel.applyImmediately, session.applyModeDisabledReason ?? editing.statusModel.message)
        editing.select(selection)
        editing.deleteSelection()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let immediate = await editing.document.snapshot().stateDigest
        XCTAssertEqual(immediate, applied)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        await session.shutdown()
    }

    func testFillAndObjectDataRespectTheSameGlobalMode() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let disk = try Data(contentsOf: fixture.file)
        let region = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 1, y: 0, z: 1))
        for immediate in [false, true] {
            session.setApplyImmediately(immediate)
            editing.select(region)
            editing.materialModel.blockIdentifier = "minecraft:dirt"
            let before = await editing.document.snapshot().stateDigest
            editing.propose(erase: false)
            await editing.waitForAction()
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(editing.preview == nil, immediate)
            XCTAssertEqual(after == before, !immediate)
            if !immediate {
                editing.cancel()
                await editing.waitForAction()
            }
        }
        for immediate in [false, true] {
            session.setApplyImmediately(immediate)
            editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
            await editing.waitForSelection()
            editing.inspectBlock()
            await editing.waitForDataChange()
            editing.objectModel.objectNBT = "{id:'minecraft:chest',CustomChest:101L,Items:[]}"
            let before = await editing.document.snapshot().stateDigest
            editing.proposeNBT()
            await editing.waitForDataChange()
            await editing.waitForAction()
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(editing.preview == nil, immediate)
            XCTAssertEqual(after == before, !immediate)
            if !immediate {
                editing.cancel()
                await editing.waitForAction()
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        await session.shutdown()
    }
}
