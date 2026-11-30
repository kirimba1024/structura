import AppKit
import Assets
import DataEditing
import Document
import Editing
import Formats
import Jigsaw
import JigsawCore
import PixelUI
import SwiftUI
import Synchronization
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

    func testPlayerFieldsUseTheSharedSaveAndRefreshTheModelAfterWriting() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let attempts = Mutex(0)
        let players = PlayerSession(write: { player, _ in
            let attempt = attempts.withLock { count in
                count += 1
                return count
            }
            if attempt == 1 { throw WorldError.invalid("The test profile write was refused") }
            return try PlayerStorage.save(player, player.player)
        })
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]), players: players)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await players.loadIfNeeded()
        session.openPlayerDataEditor(tab: .nbt)
        let context = try XCTUnwrap(session.activeDataContext)
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        XCTAssertEqual(session.scenePlayer.displayed?.player["CustomPlayer"], .long(42))

        let panel = NSHostingView(rootView: DataWorkspace(session: session, editing: editing, players: players, context: context))
        panel.frame = CGRect(x: 0, y: 0, width: 476, height: 450)
        let toolbar = NSHostingView(rootView: ActionBar(session: session))
        toolbar.frame = CGRect(x: 0, y: 0, width: ActionBar.width, height: 36)
        func hints(_ view: NSView) -> [String] {
            if let hint = (view as? HoverHintTarget)?.accessibilityHelp() { return [hint] }
            return view.subviews.flatMap(hints)
        }
        let saveTitle = "Save player · ⌘S\n"
        await waitForLayout(panel, when: { hints(panel).contains { $0.hasPrefix("Update player preview\n") } })
        XCTAssertFalse(hints(panel).contains { $0.hasPrefix(saveTitle) })
        await waitForLayout(toolbar, when: { hints(toolbar).contains { $0.hasPrefix(saveTitle) } })

        let path = try NBTPath("CustomPlayer")
        let changed = try path.replacing(in: scenario.player.player, with: .long(43))
        let input = try SNBT.encode(changed)
        players.text = input
        let previewGeneration = session.playerData.generation
        EditorCommand.save.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(attempts.withLock { $0 }, 1)
        XCTAssertTrue(players.status.contains("test profile write was refused"), players.status)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        XCTAssertEqual(players.text, input)
        XCTAssertEqual(players.acceptedData(for: scenario.player.id)?.player.player, changed)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(session.activeDataContext?.tab, .nbt)
        XCTAssertEqual(session.playerData.generation, previewGeneration)
        XCTAssertEqual(session.scenePlayer.displayed?.player["CustomPlayer"], .long(42))

        let menus = ApplicationMenu(session: session)
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        let shortcut = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                context: nil, characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        file.update()
        XCTAssertTrue(file.performKeyEquivalent(with: shortcut))
        await session.waitForDataAcceptance()
        XCTAssertEqual(attempts.withLock { $0 }, 2)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, changed)
        XCTAssertEqual(session.scenePlayer.displayed?.player["CustomPlayer"], .long(43))

        let next = try path.replacing(in: changed, with: .long(44))
        players.text = try SNBT.encode(next)
        file.update()
        let save = try XCTUnwrap(file.item(withTitle: "Save player"))
        _ = save.target?.perform(try XCTUnwrap(save.action), with: save)
        await session.waitForDataAcceptance()
        XCTAssertEqual(attempts.withLock { $0 }, 3)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, next)
        XCTAssertEqual(session.scenePlayer.displayed?.player["CustomPlayer"], .long(44))
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(session.activeDataContext?.tab, .nbt)
        XCTAssertEqual(session.playerData.generation, previewGeneration)
        await session.shutdown()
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
            XCTAssertFalse(session.players.hasUnsavedChanges(for: profile.player.id))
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
