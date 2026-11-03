import AppKit
import Assets
import Document
import Editing
import Formats
import Jigsaw
import JigsawCore
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SaveOwnerRoutingTests: XCTestCase {
    func testCleanSelectedPlayerCannotHideUnsavedWorldChanges() async throws {
        for nested in [false, true] {
            let profile = try PlayerSaveScenario(nested: nested, rich: true)
            defer { profile.remove() }
            let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", profile.world.appendingPathComponent("logs").path]))
            session.open(profile.world, preparedMaterials: try TestResources.java1211Materials())
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing, session.details)
            await session.players.loadIfNeeded()
            let chosen = await session.players.choose(profile.player.id)
            XCTAssertTrue(chosen)
            session.choosePointerTool(.select)
            session.showPlayer(profile.player)
            await session.waitForPlayerGeometry()
            session.scenePlayer.selectDisplayed(editing: editing)
            XCTAssertEqual(session.saveOwner, .player(profile.player.id))
            XCTAssertFalse(EditorCommand.save.enabled(in: session))
            let point = BlockPosition(x: 1, y: 1, z: 1)
            let gold = BlockState(name: "minecraft:gold_block", properties: [:])
            editing.perform { document, id in try await document.fill(.init(point, point), with: gold, id: id) }
            await editing.waitForAction()
            XCTAssertTrue(editing.hasUnsavedChanges)
            XCTAssertEqual(session.saveOwner, .document)
            XCTAssertEqual(EditorCommand.save.title(in: session), "Save world")
            XCTAssertTrue(EditorCommand.save.enabled(in: session), EditorCommand.save.disabledReason(in: session) ?? "")
            EditorCommand.save.perform(in: session)
            await editing.waitForAcceptedWrites()
            XCTAssertFalse(editing.hasUnsavedChanges, editing.statusModel.fileMessage)
            XCTAssertEqual(try AnvilReader(world: profile.world).read(point.column)?.sections[point.section]?.state(1, 1, 1), gold)
            XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
            XCTAssertEqual(session.saveOwner, .player(profile.player.id))
            XCTAssertFalse(EditorCommand.save.enabled(in: session))
            await session.shutdown()
        }
    }

    func testExplicitDocumentSaveKeepsDirtyOrPendingPlayerInputAndRejectsAReplacedDocument() async throws {
        for pendingInput in [false, true] {
            let profile = try PlayerSaveScenario(nested: false, rich: true)
            defer { profile.remove() }
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            session.players.world = profile.world
            await session.players.reload()
            await session.players.choose(profile.player.id)
            session.openPlayerDataEditor()
            if pendingInput {
                let properties = session.players.propertyInput(for: profile.player.id)
                await properties.refresh(session.players.text, player: true, dataVersion: 3955)
                let health = try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] })
                properties.edit("9.25", property: health)
            } else {
                session.players.text = try SNBT.encode(profile.updated)
            }
            let playerText = session.players.text
            let point = BlockPosition(x: 1, y: 1, z: 1)
            let gold = BlockState(name: "minecraft:gold_block", properties: [:])
            editing.perform { document, id in try await document.fill(.init(point, point), with: gold, id: id) }
            await editing.waitForAction()
            XCTAssertEqual(session.saveOwner, .player(profile.player.id))
            let menu = ApplicationMenu(session: session)
            let file = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu)
            let playerSave = try XCTUnwrap(file.item(withTitle: "Save player"))
            XCTAssertEqual(playerSave.keyEquivalent, "s")
            let documentSave = try XCTUnwrap(file.item(withTitle: "Save structure"))
            XCTAssertTrue(documentSave.keyEquivalent.isEmpty)
            let validator = try XCTUnwrap(documentSave.target as? NSMenuItemValidation)
            XCTAssertTrue(validator.validateMenuItem(documentSave), documentSave.toolTip ?? "")
            _ = documentSave.target?.perform(try XCTUnwrap(documentSave.action), with: documentSave)
            await editing.waitForAcceptedWrites()
            XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), gold)
            XCTAssertFalse(editing.hasUnsavedChanges)
            XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
            XCTAssertEqual(session.players.text, playerText)
            XCTAssertTrue(session.players.hasUnsavedChanges(for: profile.player.id))
            XCTAssertEqual(session.players.hasPendingInput(for: profile.player.id), pendingInput)
            let savedBytes = try Data(contentsOf: fixture.file)
            session.open(fixture.file)
            await session.waitForOpening()
            XCTAssertFalse(validator.validateMenuItem(documentSave))
            XCTAssertEqual(documentSave.toolTip, "The active document changed; reopen this menu")
            _ = documentSave.target?.perform(try XCTUnwrap(documentSave.action), with: documentSave)
            XCTAssertEqual(try Data(contentsOf: fixture.file), savedBytes)
            XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
            await session.shutdown()
        }
    }

    func testStaleProjectMenuCannotSaveAReplacementWithTheSameProjectID() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let workspace = session.application.jigsaw
        let original = try Data(contentsOf: fixture.file)
        let first = fixture.root.appendingPathComponent("first.structurajigsaw")
        let second = fixture.root.appendingPathComponent("second.structurajigsaw")
        try workspace.create(id: "demo:main")
        workspace.shown = true
        workspace.save(to: first)
        await workspace.waitUntilIdle()
        var project = try XCTUnwrap(workspace.project)
        project.description = "Pending first project"
        workspace.update(project, label: "Description")
        let firstBytes = try Data(contentsOf: first)
        let menus = ApplicationMenu(session: session)
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        menus.refresh(file)
        let stale = try XCTUnwrap(file.item(withTitle: "Save jigsaw project"))
        let owner = session.saveOwner
        XCTAssertTrue(try XCTUnwrap(stale.target as? NSMenuItemValidation).validateMenuItem(stale))
        try workspace.create(id: "demo:main")
        workspace.save(to: second)
        await workspace.waitUntilIdle()
        workspace.shown = true
        project = try XCTUnwrap(workspace.project)
        project.description = "Pending replacement project"
        workspace.update(project, label: "Description")
        let secondBytes = try Data(contentsOf: second)
        XCTAssertNotEqual(session.saveOwner, owner)
        XCTAssertFalse(try XCTUnwrap(stale.target as? NSMenuItemValidation).validateMenuItem(stale))
        XCTAssertEqual(stale.toolTip, "The save target changed; reopen this menu")
        _ = stale.target?.perform(try XCTUnwrap(stale.action), with: stale)
        await session.application.jigsawCommandTask?.value
        XCTAssertEqual(try Data(contentsOf: second), secondBytes)
        XCTAssertTrue(workspace.isDirty)
        menus.refresh(file)
        let current = try XCTUnwrap(file.item(withTitle: "Save jigsaw project"))
        _ = current.target?.perform(try XCTUnwrap(current.action), with: current)
        await session.application.jigsawCommandTask?.value
        XCTAssertFalse(workspace.isDirty, workspace.error)
        XCTAssertNotEqual(try Data(contentsOf: second), secondBytes)
        XCTAssertEqual(try Data(contentsOf: first), firstBytes)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testIsolateSaveUsesItsStoredStructureWhenAnotherProjectRemainsShown() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let source = try XCTUnwrap(fixture.session.editing)
        source.select(.init(.zero, .init(x: 1, y: 1, z: 1)))
        let original = try Data(contentsOf: fixture.file)
        fixture.session.isolateSelection()
        await fixture.session.workshop.waitUntilReady()
        let child = try XCTUnwrap(fixture.session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.isIsolatedWorkspace)
        let output = fixture.root.appendingPathComponent("independent.nbt")
        try await copy.saveAccepted(refreshView: false, destination: output)
        let workspace = child.application.jigsaw
        try workspace.create(id: "demo:retained")
        let projectFile = fixture.root.appendingPathComponent("retained.structurajigsaw")
        workspace.save(to: projectFile)
        await workspace.waitUntilIdle()
        let projectBytes = try Data(contentsOf: projectFile)
        var project = try XCTUnwrap(workspace.project)
        project.description = "Unsaved project input"
        workspace.update(project, label: "Description")
        workspace.shown = true
        copy.perform { document, id in
            try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await copy.waitForAction()
        XCTAssertEqual(child.saveOwner, .document)
        XCTAssertEqual(EditorCommand.save.title(in: child), "Save structure")
        XCTAssertTrue(EditorCommand.save.hint(in: child).contains("this document"))
        XCTAssertTrue(EditorCommand.save.enabled(in: child), EditorCommand.save.disabledReason(in: child) ?? "")
        EditorCommand.save.perform(in: child)
        await copy.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:gold_block")
        XCTAssertFalse(copy.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: projectFile), projectBytes)
        XCTAssertTrue(workspace.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await fixture.session.shutdown()
    }

    func testVisiblePlayerFieldsKeepPriorityOverARetainedProject() async throws {
        let profile = try PlayerSaveScenario(nested: false, rich: true)
        defer { profile.remove() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let original = try Data(contentsOf: fixture.file)
        session.players.world = profile.world
        await session.players.reload()
        await session.players.choose(profile.player.id)
        session.players.text = try SNBT.encode(profile.updated)
        session.openPlayerDataEditor()
        try session.application.jigsaw.create(id: "demo:retained")
        session.application.jigsaw.shown = true
        XCTAssertEqual(session.saveOwner, .player(profile.player.id))
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save player")
        XCTAssertTrue(EditorCommand.save.hint(in: session).contains("this player's"))
        XCTAssertTrue(EditorCommand.save.enabled(in: session), EditorCommand.save.disabledReason(in: session) ?? "")
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.player, profile.updated)
        XCTAssertTrue(session.application.jigsaw.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }
}
