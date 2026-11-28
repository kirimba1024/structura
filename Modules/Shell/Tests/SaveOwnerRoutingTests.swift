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
    func testCleanSelectedPlayerKeepsItsSaveTargetAndWorldSaveRemainsExplicit() async throws {
        for nested in [false, true] {
            let profile = try PlayerSaveScenario(nested: nested, rich: true)
            defer { profile.remove() }
            let region = profile.world.appendingPathComponent("region/r.0.0.mca")
            let metadata = profile.world.appendingPathComponent("level.dat")
            let originalRegion = try Data(contentsOf: region)
            let originalMetadata = try Data(contentsOf: metadata)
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
            XCTAssertEqual(session.saveOwner, .player(profile.player.id))
            XCTAssertEqual(EditorCommand.save.title(in: session), "Save player")
            XCTAssertFalse(EditorCommand.save.enabled(in: session))
            session.openPlayerDataEditor()
            XCTAssertEqual(session.saveOwner, .player(profile.player.id))
            let file = NSMenu(title: "File")
            let menus = ApplicationMenu(session: session)
            menus.refresh(file)
            let playerText = session.players.text
            let playerSave = try XCTUnwrap(file.item(withTitle: "Save player"))
            XCTAssertEqual(playerSave.keyEquivalent, "s")
            XCTAssertTrue(playerSave.keyEquivalentModifierMask.contains(.command))
            let playerValidator = try XCTUnwrap(playerSave.target as? NSMenuItemValidation)
            XCTAssertFalse(playerValidator.validateMenuItem(playerSave))
            XCTAssertEqual(playerSave.toolTip, "All player changes are saved")
            _ = playerSave.target?.perform(try XCTUnwrap(playerSave.action), with: playerSave)
            await session.waitForDataAcceptance()
            await editing.waitForAcceptedWrites()
            XCTAssertTrue(editing.hasUnsavedChanges)
            XCTAssertEqual(try Data(contentsOf: region), originalRegion)
            XCTAssertEqual(try Data(contentsOf: metadata), originalMetadata)
            XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
            XCTAssertEqual(session.players.text, playerText)

            let documentSave = try XCTUnwrap(file.item(withTitle: "Save world"))
            XCTAssertTrue(documentSave.keyEquivalent.isEmpty)
            XCTAssertTrue(try XCTUnwrap(documentSave.target as? NSMenuItemValidation).validateMenuItem(documentSave))
            _ = documentSave.target?.perform(try XCTUnwrap(documentSave.action), with: documentSave)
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
            XCTAssertTrue(session.players.hasUnacceptedInput(for: profile.player.id))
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
        try await workspace.openExample().value
        let projectBefore = workspace.project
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
        XCTAssertEqual(workspace.project, projectBefore)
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
        try await session.application.jigsaw.openExample().value
        session.application.jigsaw.shown = true
        XCTAssertEqual(session.saveOwner, .player(profile.player.id))
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save player")
        XCTAssertTrue(EditorCommand.save.hint(in: session).contains("this player's"))
        XCTAssertTrue(EditorCommand.save.enabled(in: session), EditorCommand.save.disabledReason(in: session) ?? "")
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.player, profile.updated)
        XCTAssertEqual(session.application.jigsaw.project?.id, "structura:example")
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }
}
