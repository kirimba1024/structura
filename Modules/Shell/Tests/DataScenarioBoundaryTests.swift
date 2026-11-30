import AppKit
import DataEditing
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DataScenarioBoundaryTests: XCTestCase {
    func testApplyChangesLeavesOtherObjectAndProfileInputUntouchedAndSaveWritesOnlyTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let player = try PlayerSaveScenario(nested: false)
        defer { player.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        let original = try Data(contentsOf: fixture.file)
        session.players.world = player.world
        await session.players.reload()
        await session.players.choose(player.player.id)
        session.players.text = try SNBT.encode(player.updated)
        let profileInput = session.players.text
        let other = BlockPosition(x: 1, y: 0, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(other, other), with: BlockState(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        _ = editing.objectModel.dataInput.install(.block(other), revision: editing.documentRevision, text: "{}", reload: false)
        editing.objectModel.dataInput.blockText = "{Foreign: 84L}"
        let otherDraft = try XCTUnwrap(editing.objectModel.dataInput.pending.first)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        let draft = try XCTUnwrap(editing.objectModel.dataInput.current(.block(point)))
        let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        input.choose(0, entries: [:])
        input.item = "minecraft:diamond"
        input.countText = "11"
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save structure")
        XCTAssertFalse(EditorCommand.save.enabled(in: session))
        EditorCommand.save.perform(in: session)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(editing.statusModel.history.worldActions, 2)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(editing.objectModel.dataInput.pending.map(\.text), [otherDraft.text])
        XCTAssertEqual(session.players.text, profileInput)
        XCTAssertEqual(try Data(contentsOf: player.file), player.original)
        XCTAssertFalse(EditorCommand.save.enabled(in: session))
        XCTAssertTrue(editing.objectModel.dataInput.discard(otherDraft))
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(other)?.name, "minecraft:glass")
        XCTAssertEqual(saved.objects.first { $0.position == point }?.data["Items"]?.items.first?["count"], .int(11))
        XCTAssertEqual(saved.objects.first { $0.position == point }?.data["CustomChest"], .long(99))
        XCTAssertEqual(session.players.text, profileInput)
        XCTAssertEqual(try Data(contentsOf: player.file), player.original)
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testDataPreviewProducesANewVisibleFrameWhileFormInputStaysIsolated() async throws {
        let scenario = try DataPreviewScenario()
        defer { scenario.fixture.remove() }
        try await scenario.open()
        try await scenario.preview()
        try await scenario.cancel()
        await scenario.session.shutdown()
    }

    func testQueuedApplyCannotUseAReplacementSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        editing.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123)))
        let input = editing.objectModel.objectNBT
        EditorCommand.apply.perform(in: session)
        session.showScene()
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        await session.waitForDataAcceptance()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        XCTAssertEqual(editing.objectModel.dataInput.current(.block(point))?.text, input)
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(99))
        await session.shutdown()
    }

    func testIsolatedFieldsApplyAndSaveOnlyTheIndependentStructure() async throws {
        try await checkIndependentStructureSave()
    }

    private func checkIndependentStructureSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let source = try XCTUnwrap(session.editing)
        source.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await source.waitForSelection()
        let revision = source.documentRevision
        let history = source.statusModel.history
        let sourceInput = source.objectModel.objectNBT
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(copy === source)
        XCTAssertFalse(copy.document === source.document)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(copy.documentBounds, BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        let saved = fixture.root.appendingPathComponent("isolated-fields.nbt")
        let placeholder = try XCTUnwrap(copy.structure).file
        copy.choose(.zero, extending: false)
        await copy.waitForSelection()
        child.openDataEditor()
        await copy.waitForDataChange()
        XCTAssertNotNil(child.dataEditor)
        copy.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(copy.objectModel.objectNBT), with: .long(123)))
        EditorCommand.apply.perform(in: child)
        await child.waitForDataAcceptance()
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertEqual(copy.statusModel.history.entries.count, 1)
        XCTAssertTrue(copy.statusModel.isDirty)
        XCTAssertEqual(source.documentRevision, revision)
        XCTAssertEqual(source.statusModel.history, history)
        XCTAssertEqual(source.objectModel.objectNBT, sourceInput)
        XCTAssertEqual(EditorCommand.save.title(in: child), "Save structure")
        XCTAssertTrue(EditorCommand.save.enabled(in: child))
        try await copy.saveAccepted(refreshView: false, destination: saved)
        let first = AsyncTestCheckpoint(try StructureFormat.read(saved))
        XCTAssertEqual(first.value.objects.first?.position, .zero)
        XCTAssertEqual(first.value.objects.first?.data["CustomChest"], .long(123))
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertFalse(copy.statusModel.isDirty)
        XCTAssertFalse(copy.isNewStructure)
        copy.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(copy.objectModel.objectNBT), with: .long(124)))
        EditorCommand.apply.perform(in: child)
        await child.waitForDataAcceptance()
        XCTAssertEqual(copy.statusModel.history.entries.count, 2)
        XCTAssertTrue(EditorCommand.save.enabled(in: child))
        EditorCommand.save.perform(in: child)
        await copy.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(saved).objects.first?.data["CustomChest"], .long(124))
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertFalse(copy.statusModel.isDirty)
        XCTAssertEqual(source.documentRevision, revision)
        XCTAssertEqual(source.statusModel.history, history)
        XCTAssertEqual(source.objectModel.objectNBT, sourceInput)
        XCTAssertFalse(source.statusModel.isDirty)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertEqual(session.cameraPresentation, camera.value)
        await session.shutdown()
    }

    func testSceneSaveShortcutAcceptsOnlyThePlayerPreviewAndLeavesWorldEditsUnsaved() async throws {
        let scenario = try SaveOwnerScenario()
        defer { scenario.fixture.remove() }
        try await scenario.open()
        try await scenario.saveScenePreview()
        await scenario.session.shutdown()
    }

    func testProfileSaveOwnerIsTheSameInPropertiesAndIndividualWithAndWithoutTheEditor() async throws {
        let scenario = try SaveOwnerScenario()
        defer { scenario.fixture.remove() }
        try await scenario.open()
        for screen in 0...2 { try await scenario.saveProfile(screen: screen) }
        await scenario.session.shutdown()
    }

    func testAnAlreadyOpenedSaveMenuCannotChangeFromProfileToWorld() async throws {
        let scenario = try SaveOwnerScenario()
        defer { scenario.fixture.remove() }
        try await scenario.open()
        try scenario.changeOwnerAfterOpeningMenu()
        await scenario.session.shutdown()
    }
}

@MainActor private final class DataPreviewScenario {
    let fixture: EditorFeedbackFixture
    var session: DocumentSession { fixture.session }
    private var editing: EditingSession!
    private var viewport: MetalViewport!
    private var texture: (any MTLTexture)!
    private var camera: CameraSnapshot!
    private var original: Data!
    private var pixels: [UInt8] = []
    private var selected: WorldEntity!

    init() throws { fixture = try EditorFeedbackFixture() }

    func open() async throws {
        original = try Data(contentsOf: fixture.file)
        await fixture.open()
        editing = try XCTUnwrap(session.editing)
        _ = try await waitForTerrain(try XCTUnwrap(session.coordinator))
        selected = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(selected)
        await editing.waitForSelection()
        session.openDataEditor(entities: true)
        await editing.waitForDataChange()
        session.viewOptions.animatedTextures = false
        session.camera.position = SIMD3(2.1, 2.2, -4)
        session.camera.yaw = 0
        session.camera.pitch = 5
        viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 480)
        viewport.layout()
        texture = try SceneCapture.texture(in: session, width: 416, height: 192)
        camera = CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: 1040 / 480, inputAt: nil)
        var frame = try XCTUnwrap(viewport.presentationFrame(texture: texture, camera: camera))
        frame.time = 0
        frame.effectTime = 0
        pixels = try await SceneCapture.pixels(frame, in: session)
        XCTAssertNil(viewport.presentationFrame(texture: texture, camera: camera))
    }

    func preview() async throws {
        guard case .compound(var fields) = selected.data else { return XCTFail("Entity compound") }
        fields["IsBaby"] = .byte(1)
        editing.objectModel.entitiesNBT = try SNBT.encode(.compound(["Entities": .list(type: 10, [.compound(fields)])]))
        editing.proposeEntities()
        await editing.waitForDataChange()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview, editing.statusModel.fileMessage)
        XCTAssertNotNil(session.dataEditor)
        XCTAssertFalse(session.acceptsSceneInput)
        XCTAssertFalse(session.canPickScene)
        XCTAssertFalse(session.canBrushScene)
        XCTAssertFalse(session.canManipulateScene)
        session.pickTarget(fixture.ray(8.5), extending: false)
        XCTAssertEqual(editing.selectedEntity, selected)
        var frame = try XCTUnwrap(viewport.presentationFrame(texture: texture, camera: camera))
        XCTAssertNotNil(frame.preview)
        XCTAssertEqual(editing.presentedPreview?.generation, editing.previewGeneration)
        frame.time = 0
        frame.effectTime = 0
        let shown = try await SceneCapture.pixels(frame, in: session)
        XCTAssertNotEqual(shown, pixels)
        XCTAssertNil(viewport.presentationFrame(texture: texture, camera: camera))
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
    }

    func cancel() async throws {
        EditorCommand.cancel.perform(in: session)
        await session.waitForDataAcceptance()
        await editing.previewWork.wait()
        var frame = try XCTUnwrap(viewport.presentationFrame(texture: texture, camera: camera))
        XCTAssertNil(frame.preview)
        frame.time = 0
        frame.effectTime = 0
        let restored = try await SceneCapture.pixels(frame, in: session)
        XCTAssertEqual(restored, pixels)
        XCTAssertNotNil(session.dataEditor)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
    }
}

@MainActor private final class SaveOwnerScenario {
    let fixture: PlayerSaveScenario
    let session: DocumentSession
    private var editing: EditingSession!
    private var region: Data!
    private var metadata: Data!

    init() throws {
        fixture = try PlayerSaveScenario(nested: false, rich: true)
        session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.world.appendingPathComponent("logs").path]))
    }

    func open() async throws {
        region = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        metadata = try Data(contentsOf: fixture.world.appendingPathComponent("level.dat"))
        session.open(fixture.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        editing = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        await session.players.choose(fixture.player.id)
        session.showPlayer(fixture.player)
        await session.waitForPlayerGeometry()
        session.scenePlayer.selectDisplayed(editing: editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await editing.waitForAction()
    }

    func saveScenePreview() async throws {
        session.entityTransform.activate(in: session)
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position.x += 2
        session.entityTransform.update(pose, in: session)
        await session.entityTransform.waitUntilIdle()
        XCTAssertTrue(session.entityTransform.hasPlayerPreview)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
        try await saveFromMenu()
        XCTAssertFalse(session.entityTransform.hasPlayerPreview)
        XCTAssertEqual(try PlayerStorage.list(fixture.world).first?.position?.x, 10.25)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
    }

    func saveProfile(screen: Int) async throws {
        session.showScene()
        session.openPlayerDataEditor(tab: screen == 0 ? .properties : screen == 1 ? .inventory : .nbt)
        let text = try SNBT.encode(try NBTPath("CustomPlayer").replacing(in: SNBT.decode(session.players.text), with: .long(Int64(100 + screen))))
        session.players.text = text
        try await saveFromMenu()
        XCTAssertEqual(try PlayerStorage.list(fixture.world).first?.player["CustomPlayer"], .long(Int64(100 + screen)))
        XCTAssertFalse(session.players.hasUnsavedChanges)
    }

    func changeOwnerAfterOpeningMenu() throws {
        session.players.text = try SNBT.encode(fixture.updated)
        let menu = ApplicationMenu(session: session)
        let item = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu?.item(withTitle: "Save player"))
        session.choosePointerTool(.paint)
        XCTAssertEqual(session.saveOwner, .document)
        let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
        XCTAssertFalse(validator.validateMenuItem(item))
        XCTAssertEqual(item.toolTip, "The save target changed; reopen this menu")
        _ = item.target?.perform(try XCTUnwrap(item.action), with: item)
        XCTAssertFalse(session.dataWork.accepting)
        XCTAssertFalse(editing.fileBusy)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), region)
    }

    private func saveFromMenu() async throws {
        XCTAssertEqual(session.saveOwner, .player(fixture.player.id))
        XCTAssertEqual(EditorCommand.save.title(in: session), "Save player")
        let menu = ApplicationMenu(session: session)
        let item = try XCTUnwrap(menu.root.item(withTitle: "File")?.submenu?.item(withTitle: "Save player"))
        XCTAssertEqual(item.keyEquivalent, "s")
        let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
        XCTAssertTrue(validator.validateMenuItem(item), item.toolTip ?? "")
        _ = item.target?.perform(try XCTUnwrap(item.action), with: item)
        await session.waitForDataAcceptance()
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), region)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("level.dat")), metadata)
        XCTAssertTrue(editing.statusModel.isDirty)
    }
}
