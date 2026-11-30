import AppKit
import DataEditing
import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OwnedAuxiliaryActionsTests: XCTestCase {
    func testBrowsingAProfileKeepsTheOpenEditorAndExplicitPropertiesChangesItsWholeTarget() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let other = try secondProfile(scenario)
        let session = try await open(scenario)
        session.openPlayerDataEditor()
        let context = try XCTUnwrap(session.activeDataContext)
        session.players.text = try SNBT.encode(scenario.updated)
        try await session.players.acceptInventoryInput(for: scenario.player.id)
        session.players.text = session.players.text.replacingOccurrences(of: "42L", with: "43L")
        let input = session.players.text
        WorkspaceCommand.players.perform(in: session)
        let inspected = try await session.players.inspectProfile(other.id)
        XCTAssertEqual(inspected.id, other.id)
        XCTAssertEqual(session.players.chosen, scenario.player.id)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(session.players.text, input)
        session.sheet = nil
        XCTAssertEqual(session.players.text, input)
        WorkspaceCommand.players.perform(in: session)
        let returned = await session.openPlayerProperties(scenario.player.id)
        XCTAssertTrue(returned)
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(session.players.text, input)
        WorkspaceCommand.players.perform(in: session)
        let opened = await session.openPlayerProperties(other.id)
        XCTAssertTrue(opened)
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.players.chosen, other.id)
        XCTAssertEqual(session.activeDataContext?.playerID, other.id)
        XCTAssertNotEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(session.players.acceptedData(for: scenario.player.id)?.player.player, scenario.updated)
        XCTAssertFalse(session.players.hasUnacceptedInput(for: scenario.player.id))
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testSavingTheBrowsedProfileDoesNotSwitchOrAcceptTheOpenProfilesInput() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let other = try secondProfile(scenario)
        let session = try await open(scenario)
        await session.players.choose(other.id)
        session.players.text = try SNBT.encode(scenario.updated)
        try await session.players.acceptInventoryInput(for: other.id)
        await session.players.choose(scenario.player.id)
        session.openPlayerDataEditor()
        let context = try XCTUnwrap(session.activeDataContext)
        session.players.text = session.players.text.replacingOccurrences(of: "42L", with: "43L")
        let input = session.players.text
        WorkspaceCommand.players.perform(in: session)
        let saving = try XCTUnwrap(session.requestPlayerSaveData(for: other.id))
        await saving.value
        XCTAssertEqual(session.players.chosen, scenario.player.id)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(session.players.text, input)
        XCTAssertTrue(session.players.hasUnacceptedInput)
        XCTAssertFalse(session.players.hasUnsavedChanges(for: other.id))
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first { $0.id == other.id }?.player, scenario.updated)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testCollectionAndFocusPauseKeepPinnedPlacementThroughApplyAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        editing.setPlacementCoordinate(.x, to: 3)
        editing.setPlacementCoordinate(.y, to: 1)
        editing.setPlacementCoordinate(.z, to: 1)
        await editing.previewWork.wait()
        let plan = try XCTUnwrap(editing.preview?.placement)
        let before = await editing.document.snapshot()
        session.workshop.collection.configureSavedCopies(directory: nil)
        session.workshop.collection.load(fixture.root)
        await session.workshop.collection.waitUntilIdle()
        session.workshop.browseCollection()
        await session.workshop.collection.waitUntilIdle()
        XCTAssertTrue(editing.placement.pinnedCopy)
        XCTAssertEqual(editing.preview?.placement?.origin, plan.origin)
        session.workshop.collectionShown = false
        session.releaseInput()
        XCTAssertTrue(editing.placement.pinnedCopy)
        XCTAssertEqual(editing.preview?.placement?.contentID, plan.contentID)
        editing.apply()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = await editing.document.snapshot()
        XCTAssertEqual(restored.stateDigest, before.stateDigest)
        await session.shutdown()
    }

    func testLightingMenuAndButtonKeepTheDataContextAndUnacceptedInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForAction()
        let context = try XCTUnwrap(session.activeDataContext)
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "99L", with: "103L")
        let input = editing.objectModel.objectNBT
        let history = await editing.document.history()
        session.toggleLighting()
        XCTAssertTrue(session.lightingShown)
        let menu = ApplicationMenu(session: session)
        let view = try XCTUnwrap(menu.root.item(withTitle: "View")?.submenu)
        let lighting = try XCTUnwrap(view.item(withTitle: "Lighting…"))
        XCTAssertTrue(try XCTUnwrap(lighting.target as? NSMenuItemValidation).validateMenuItem(lighting))
        _ = lighting.target?.perform(try XCTUnwrap(lighting.action), with: lighting)
        XCTAssertFalse(session.lightingShown)
        XCTAssertEqual(session.activeDataContext?.id, context.id)
        XCTAssertEqual(editing.objectModel.objectNBT, input)
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        let unchanged = await editing.document.history()
        XCTAssertEqual(unchanged, history)
        await session.shutdown()
    }

    func testPaletteAndRegionChoicesBelongToTheIsolateStructureAndCancelKeepsItsEdits() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        for litematic in [false, true] {
            let file = fixture.root.appendingPathComponent(litematic ? "variants.litematic" : "variants.nbt")
            let root = try variantRoot(fixture.value, litematic: litematic)
            try StructureFormat.writeRoot(root, to: file)
            let original = try Data(contentsOf: file)
            try await session.workshop.openForEditing(file)
            let room = try XCTUnwrap(session.workshop.activeEditor)
            let editing = try XCTUnwrap(room.editing)
            let source = try XCTUnwrap(editing.structure)
            let menus = ApplicationMenu(session: session)
            let content = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu?.item(withTitle: "Structure content")?.submenu)
            let choices = try XCTUnwrap(content.item(withTitle: litematic ? "Regions" : "Palette")?.submenu)
            XCTAssertNotNil(choices.item(withTitle: litematic ? "Second" : "Palette 2"))
            XCTAssertTrue(room.isIsolatedWorkspace)
            XCTAssertEqual(source.paletteCount, litematic ? 1 : 2)
            XCTAssertEqual(source.regionNames.count, litematic ? 2 : 0)
            editing.perform { document, id in
                try await document.fill(.init(.zero, .zero), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
            }
            await editing.waitForAction()
            await room.chooseStructureView(region: litematic ? "Second" : nil, paletteIndex: litematic ? 0 : 1)?.value
            XCTAssertTrue(room.editing === editing)
            XCTAssertTrue(editing.hasUnsavedChanges)
            XCTAssertEqual(try Data(contentsOf: file), original)
            editing.undo()
            await editing.waitForAction()
            await room.chooseStructureView(region: litematic ? "Second" : nil, paletteIndex: litematic ? 0 : 1)?.value
            XCTAssertTrue(room.isIsolatedWorkspace)
            XCTAssertEqual(room.editing?.structure?.region, litematic ? "Second" : nil)
            XCTAssertEqual(room.editing?.structure?.paletteIndex, litematic ? 0 : 1)
        }
        await session.shutdown()
    }

    private func open(_ scenario: PlayerSaveScenario) async throws -> DocumentSession {
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        return session
    }

    private func secondProfile(_ scenario: PlayerSaveScenario) throws -> PlayerData {
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        try scenario.original.write(to: file)
        return try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.file.lastPathComponent == file.lastPathComponent })
    }

    private func variantRoot(_ value: BlockClipboard, litematic: Bool) throws -> NBT {
        if litematic {
            guard case .compound(var root) = try LitematicFormat.root(value), case .compound(var regions)? = root["Regions"],
                case .compound(var second)? = regions.values.first
            else { throw WorldError.invalid("Missing Litematic region") }
            second["Position"] = .compound(["x": .int(Int32(value.size.x)), "y": .int(0), "z": .int(0)])
            second["Entities"] = .list(type: 10, [])
            regions["Second"] = .compound(second)
            root["Regions"] = .compound(regions)
            return .compound(root)
        }
        guard case .compound(var root) = try StructureFormat.root(value, spongeVersion: nil), let palette = root["palette"] else {
            throw WorldError.invalid("Missing Java palette")
        }
        root.removeValue(forKey: "palette")
        root["palettes"] = .list(type: 9, [palette, palette])
        return .compound(root)
    }
}
