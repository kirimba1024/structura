import AppKit
import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class WorkspaceNavigationTests: XCTestCase {
    func testMapDataAndToolsCancelUnacceptedFieldsAndPreserveAnExplicitPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        let selection = editing.selection
        session.maps.radius = 12
        session.openTools(.changedFiles)
        session.openMap(.north)
        XCTAssertTrue(session.maps.shown)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(session.dataEditor)
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertFalse(session.maps.shown)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(session.dataEditor?.target, .block)
        let originalText = editing.objectModel.objectNBT
        let root = try SNBT.decode(originalText)
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: root, with: .long(101)))
        session.openMap(.east)
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(session.maps.projection, .east)
        XCTAssertEqual(session.maps.radius, 12)
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertEqual(try SNBT.decode(editing.objectModel.objectNBT)["CustomChest"], .long(99))
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: root, with: .long(101)))
        editing.proposeNBT()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview)
        XCTAssertNotNil(editing.preview)
        session.openTools(.changedFiles)
        XCTAssertFalse(session.maps.shown)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertNotNil(editing.preview)
        session.openMap(.top)
        session.closeTools()
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(editing.selection, selection)
        editing.apply()
        await editing.waitForDataChange()
        let changed = try await editing.document.column(point.column)
        XCTAssertEqual(changed?.blockEntities.first?.data["CustomChest"], .long(101))
        let applied = try XCTUnwrap(editing.statusModel.history.entries.last { editing.editHistory.worldCommand($0) != nil })
        editing.restoreHistory(to: applied.index - 1)
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.blockEntities.first?.data["CustomChest"], .long(99))
        editing.cancel()
        await editing.previewWork.wait()
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.value.entities![0]])).first)
        editing.selectCreature(entity)
        await editing.waitForSelection()
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        let path = NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")])
        let creatures = try SNBT.decode(editing.objectModel.entitiesNBT)
        editing.objectModel.entitiesNBT = try SNBT.encode(path.replacing(in: creatures, with: .long(44)))
        session.openMap(.north)
        WorkspaceCommand.editData.perform(in: session)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.target, .entities)
        XCTAssertEqual(path.value(in: try SNBT.decode(editing.objectModel.entitiesNBT)), .long(42))
        editing.inspectEntities()
        await editing.waitForDataChange()
        XCTAssertEqual(path.value(in: try SNBT.decode(editing.objectModel.entitiesNBT)), .long(42))
        await session.shutdown()
    }

    func testEditSearchAndSelectionPropertiesKeepTheirOwnAvailability() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        let menus = ApplicationMenu(session: session)
        let edit = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu)
        let objects = try XCTUnwrap(menus.root.item(withTitle: "Selection")?.submenu)
        let first = try XCTUnwrap(edit.item(withTitle: WorkspaceCommand.findObjects.title))
        for item in [first] {
            XCTAssertTrue(try available(item))
            try invoke(item)
            XCTAssertEqual(session.toolWorkspace, .search)
            session.closeTools()
        }
        let data = try XCTUnwrap(objects.item(withTitle: WorkspaceCommand.editData.title))
        XCTAssertFalse(try available(data))
        editing.choose(.zero, extending: false)
        await editing.waitForSelection()
        XCTAssertTrue(try available(data))
        try invoke(data)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.target, .block)
        session.closeDataEditor()
        editing.select(BlockSelection(.zero, .init(x: 4, y: 3, z: 4)))
        await editing.waitForSelection()
        menus.refresh(objects)
        let regionData = try XCTUnwrap(objects.item(withTitle: WorkspaceCommand.editData.title))
        XCTAssertTrue(try available(regionData))
        try invoke(regionData)
        await editing.waitForDataChange()
        XCTAssertEqual(session.dataEditor?.target, .block)
        XCTAssertTrue(session.dataEditor?.bulkBlocks == true)
        XCTAssertEqual(session.dataEditor?.request?.selection, editing.selection)
        session.closeDataEditor()
        editing.replacePreview(.edit(RegionEdit(selection: try XCTUnwrap(editing.selection), state: .air), label: "Erase"), accepting: editing.previewDataInput)
        XCTAssertFalse(try available(data))
        try invoke(data)
        XCTAssertNil(session.dataEditor)
        XCTAssertNotNil(editing.preview)
        session.exit.request()
        for item in [first] {
            XCTAssertFalse(try available(item))
            try invoke(item)
        }
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertNil(session.toolWorkspace)
        await session.shutdown()
    }

    func testFailedOpenKeepsTheDataWorkspaceAndReopenReturnsToScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let context = DataEditorContext(target: .block, title: "Draft")
        session.showWorkspace(.data(context))
        XCTAssertFalse(session.showsScene)
        XCTAssertFalse(session.acceptsSceneInput)
        session.open(fixture.root.appendingPathComponent("missing.nbt"), preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        XCTAssertEqual(session.dataEditor?.id, context.id)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertFalse(session.maps.shown)
        await fixture.open()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.acceptsSceneInput)
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertFalse(session.maps.shown)
        session.openTools(.changedFiles)
        await session.shutdown()
        XCTAssertTrue(session.showsScene)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertFalse(session.acceptsSceneInput)
    }

    func testMenuCommandsCannotChangeTheRetainedDocumentDuringOpening() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
        await editing.refreshStatus()
        let menus = ApplicationMenu(session: session)
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        let edit = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu)
        let save = try XCTUnwrap(file.item(withTitle: EditorCommand.save.title(in: session)))
        let undo = try XCTUnwrap(edit.item(withTitle: EditorCommand.undo.title(in: session)))
        XCTAssertTrue(try available(save))
        XCTAssertTrue(try available(undo))
        session.open(fixture.root.appendingPathComponent("missing.nbt"), preparedMaterials: editing.exportMaterials)
        for item in [save, undo] {
            XCTAssertFalse(try available(item))
            try invoke(item)
        }
        for command in EditorCommand.allCases {
            XCTAssertEqual(command.disabledReason(in: session), "Wait for the document to finish opening")
            command.perform(in: session)
        }
        let state = await editing.document.status()
        XCTAssertEqual(state.revision, 1)
        XCTAssertTrue(state.isDirty)
        session.cancelOpening()
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(try available(save))
        XCTAssertTrue(try available(undo))
        await session.shutdown()
    }

    func testOldMenuCannotActAfterReopeningTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let old = try XCTUnwrap(session.editing)
        old.choose(.zero, extending: false)
        await old.waitForSelection()
        let menus = ApplicationMenu(session: session)
        let edit = try XCTUnwrap(menus.root.item(withTitle: "Edit")?.submenu)
        let clear = try XCTUnwrap(edit.item(withTitle: "Deselect"))
        XCTAssertEqual(clear.keyEquivalent, "a")
        XCTAssertEqual(clear.keyEquivalentModifierMask, [.command, .shift])
        let find = try XCTUnwrap(edit.item(withTitle: WorkspaceCommand.findObjects.title))
        XCTAssertTrue(try available(clear))
        XCTAssertTrue(try available(find))
        let oldSelection = old.selection
        await fixture.open()
        let current = try XCTUnwrap(session.editing)
        XCTAssertFalse(current === old)
        current.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await current.waitForSelection()
        let currentSelection = current.selection
        for item in [clear, find] {
            XCTAssertFalse(try available(item))
            try invoke(item)
        }
        XCTAssertEqual(old.selection, oldSelection)
        XCTAssertEqual(current.selection, currentSelection)
        XCTAssertNil(session.toolWorkspace)
        menus.refresh(edit)
        let refreshed = try XCTUnwrap(edit.item(withTitle: WorkspaceCommand.findObjects.title))
        XCTAssertTrue(try available(refreshed))
        try invoke(refreshed)
        XCTAssertEqual(session.toolWorkspace, .search)
        await session.shutdown()
    }

    func testOldMenuCannotCrossTheWorldAndStructureWorkspace() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.zero, extending: false)
        await editing.waitForSelection()
        let menus = ApplicationMenu(session: session)
        let objects = try XCTUnwrap(menus.root.item(withTitle: "Selection")?.submenu)
        let original = try XCTUnwrap(objects.item(withTitle: WorkspaceCommand.editData.title))
        try StructureFormat.write(fixture.value, to: fixture.root.appendingPathComponent("workspace.nbt"))
        try await session.workshop.openForEditing(fixture.root.appendingPathComponent("workspace.nbt"))
        let child = try XCTUnwrap(session.workshop.activeEditor)
        await child.waitForOpening()
        let childEditing = try XCTUnwrap(child.editing, child.details)
        childEditing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await childEditing.waitForSelection()
        XCTAssertFalse(try available(original))
        try invoke(original)
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(child.dataEditor)
        menus.refresh(objects)
        let current = try XCTUnwrap(objects.item(withTitle: WorkspaceCommand.editData.title))
        XCTAssertTrue(try available(current))
        session.workshop.returnToDocument()
        XCTAssertFalse(try available(current))
        try invoke(current)
        XCTAssertNil(session.dataEditor)
        XCTAssertNil(child.dataEditor)
        await session.shutdown()
    }

    func testSelectedPlayerOpensItsDataAndLeavingCancelsAPendingRequest() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let data: NBT = .compound([
            "Name": .string("Kiri"), "UUID": .ints([1, 2, 3, 4]), "Dimension": .string("minecraft:overworld"),
            "Pos": .list(type: 6, [.double(4.5), .double(16), .double(4.5)]), "Inventory": .list(type: 10, []), "CustomPlayer": .long(42),
        ])
        let root: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "Player": data])])
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        session.players.world = world
        await session.players.reload()
        let player = try XCTUnwrap(session.players.selected)
        guard case .compound(var entityData) = data else { return XCTFail("Player data must be a compound") }
        entityData["id"] = .string("minecraft:player")
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(entityData)])).first)
        session.scenePlayer.show(player, entity: entity)
        session.scenePlayer.selectDisplayed(editing: editing)
        XCTAssertNil(editing.selection)
        XCTAssertTrue(WorkspaceCommand.editData.enabled(in: session))
        session.openMap(.top)
        WorkspaceCommand.editData.perform(in: session)
        XCTAssertEqual(session.dataEditor?.target, .player)
        XCTAssertEqual(session.dataEditor?.playerID, player.id)
        XCTAssertFalse(session.maps.shown)
        XCTAssertEqual(try SNBT.decode(session.players.text)["CustomPlayer"], .long(42))
        session.closeDataEditor()
        session.players.reset()
        session.players.world = world
        WorkspaceCommand.editData.perform(in: session)
        let request = session.playerData.task
        session.openTools(.changedFiles)
        await request?.value
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(session.toolWorkspace, .changedFiles)
        XCTAssertFalse(session.playerData.running)
        await session.shutdown()
    }

    private func available(_ item: NSMenuItem) throws -> Bool {
        try XCTUnwrap(item.target as? NSMenuItemValidation).validateMenuItem(item)
    }

    private func invoke(_ item: NSMenuItem) throws {
        let target = try XCTUnwrap(item.target as? NSObject)
        let action = try XCTUnwrap(item.action)
        _ = target.perform(action, with: item)
    }
}
