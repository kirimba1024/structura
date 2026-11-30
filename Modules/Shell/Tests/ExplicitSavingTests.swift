import DataEditing
import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ExplicitSavingTests: XCTestCase {
    func testAcceptedEditUndoAndRedoOnlyWriteOnExplicitSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let original = try Data(contentsOf: fixture.file)
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: glass, id: id) }
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertTrue(EditorCommand.save.enabled(in: session))
        XCTAssertTrue(editing.statusModel.canUndo)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        let saved = try Data(contentsOf: fixture.file)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.canRedo)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.undo()
        await editing.waitForAction()
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point)?.name, "minecraft:stone")
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.redo()
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point)?.name, "minecraft:stone")
        await session.shutdown()
    }

    func testApplyModeWaitsForAnExistingPreviewAndKeepsAcceptedChangesSeparateFromSaving() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.setApplyImmediately(false)
        let proposal = try EditProposal.edit(RegionEdit(selection: BlockSelection(point, point), state: glass), label: "Preview glass")
        editing.replacePreview(proposal, accepting: editing.previewDataInput)
        await editing.previewWork.wait()
        let previewTicket = editing.previewTicket
        session.setApplyImmediately(true)
        XCTAssertFalse(editing.brushModel.applyImmediately)
        XCTAssertEqual(editing.previewTicket, previewTicket)
        XCTAssertEqual(try editing.preview?.validatedEdits().map(\.state), [glass])
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        session.setApplyImmediately(true)
        XCTAssertTrue(editing.brushModel.applyImmediately)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        for tool in [PointerTool.paint, .erase, .select] {
            session.choosePointerTool(tool)
            editing.setApplyImmediately(!editing.brushModel.applyImmediately)
            XCTAssertTrue(editing.statusModel.isDirty)
            XCTAssertTrue(EditorCommand.save.enabled(in: session))
            XCTAssertEqual(editing.statusModel.history.entries.count, 1)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        }
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testBothGestureModesWaitForSaveAndSwitchingToolsKeepsAcceptedHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        for immediate in [false, true] {
            session.choosePointerTool(.paint)
            editing.setApplyImmediately(immediate)
            editing.brushModel.brushRadius = 0
            editing.brushModel.placeBlocks = false
            editing.chooseMaterial("minecraft:glass")
            editing.beginStroke(fixture.ray(immediate ? 9.5 : 8.5))
            XCTAssertFalse(editing.canChangeApplyMode)
            editing.setApplyImmediately(!immediate)
            XCTAssertEqual(editing.brushModel.applyImmediately, immediate)
            editing.releaseStroke()
            await editing.waitForStroke()
            await editing.waitForAction()
            if !immediate {
                XCTAssertNotNil(editing.preview)
                editing.setApplyImmediately(true)
                XCTAssertNotNil(editing.preview)
                editing.apply()
                await editing.waitForAction()
            }
            XCTAssertNil(editing.preview)
            XCTAssertTrue(editing.statusModel.isDirty)
            XCTAssertTrue(EditorCommand.save.enabled(in: session))
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
            session.choosePointerTool(.erase)
            XCTAssertTrue(editing.statusModel.canUndo)
        }
        XCTAssertEqual(editing.statusModel.history.entries.count, 2)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(.init(x: 8, y: 0, z: 2))?.name, "minecraft:glass")
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(.init(x: 9, y: 0, z: 2))?.name, "minecraft:glass")
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testClosingUnacceptedObjectFieldsKeepsTheAcceptedEditSaveable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        let original = try Data(contentsOf: fixture.file)
        editing.choose(chest, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let pending = try SNBT.encode(NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(200)))
        editing.objectModel.objectNBT = pending
        XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        session.closeDataEditor()
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: glass, id: id) }
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertNil(editing.objectModel.dataInput.current(.block(chest)))
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertTrue(EditorCommand.save.enabled(in: session))
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        editing.redo()
        await editing.waitForAction()
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(point), glass)
        XCTAssertEqual(saved.objects.first { $0.position == chest }?.data["CustomChest"], .long(99))
        await session.shutdown()
    }

    func testExplicitSaveFailureKeepsTheEditAndAllowsRetry() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        try FileManager.default.removeItem(at: fixture.file)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: glass, id: id) }
        await editing.waitForAction()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path))
        XCTAssertNil(editing.saveNotice)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertNotNil(editing.saveNotice)
        XCTAssertTrue(editing.statusModel.canUndo)
        try original.write(to: fixture.file)
        EditorCommand.save.perform(in: session)
        await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testVirtualStructureStaysInMemoryUntilItsFirstExplicitSave() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let bytes = try Data(contentsOf: fixture.file)
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let source = try XCTUnwrap(editing.structure).file
        editing.perform { document, id in
            try await document.fill(BlockSelection(.zero, .zero), with: BlockState(name: "minecraft:stone", properties: [:]), id: id)
        }
        await editing.waitForAction()
        XCTAssertTrue(editing.isNewStructure)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testAcceptedPlayerMoveAndHistoryWaitForSavePlayer() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let profile = try PlayerSaveScenario(nested: false)
        defer { profile.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        session.players.world = profile.player.world
        _ = await session.players.reload()
        let chosen = await session.players.choose(profile.player.id)
        XCTAssertTrue(chosen)
        let destination = PlayerDestination(position: SIMD3(40.25, 80.5, -20.75), dimension: profile.player.dimension)
        let expectedBefore = session.players.text
        let expectedAfter = try SNBT.encode(
            PlayerSupport.move(SNBT.decode(expectedBefore).preservingEmptyListTypes(from: profile.player.player), to: destination))
        let moved = await session.applyPlayerSupport(.move(destination), id: profile.player.id)
        XCTAssertTrue(moved)
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.position, profile.player.position)
        XCTAssertEqual(session.players.text, expectedAfter)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.position, profile.player.position)
        XCTAssertEqual(session.players.text, expectedBefore)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.position, profile.player.position)
        XCTAssertEqual(session.players.text, expectedAfter)
        await session.savePlayerData()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.position, destination.position)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testCameraAnglesUseTwoDegreesWithoutMovingOrClampingAnInvalidPitch() {
        XCTAssertEqual(CameraCoordinates.rotation("541", axis: 0, yaw: 0, pitch: 12), SIMD2(-179, 12))
        XCTAssertEqual(CameraCoordinates.rotation("−24,5", axis: 1, yaw: 73, pitch: 0), SIMD2(73, -24.5))
        for text in ["NaN", "inf", "91", "-90.1", ""] { XCTAssertNil(CameraCoordinates.rotation(text, axis: 1, yaw: 0, pitch: 0)) }
        XCTAssertNil(CameraCoordinates.rotation("10", axis: 2, yaw: 0, pitch: 0))
    }

    func testCameraDestinationChangesOnlyOneAxisAndRejectsInvalidNumbers() {
        let position = SIMD3<Double>(-184.25, 104.125, 145.5)
        XCTAssertEqual(CameraCoordinates.destination("−642,75", axis: 0, position: position), SIMD3(-642.75, 104.125, 145.5))
        XCTAssertEqual(CameraCoordinates.destination("77", axis: 1, position: position), SIMD3(-184.25, 77, 145.5))
        for text in ["nan", "inf", "30000001", "", "1e1000"] {
            XCTAssertNil(CameraCoordinates.destination(text, axis: 0, position: position))
        }
        XCTAssertNil(CameraCoordinates.destination("2048", axis: 1, position: position))
        XCTAssertNotNil(CameraCoordinates.destination("-2048", axis: 1, position: position))

        var camera = FlightCamera()
        camera.position = SIMD3(42, 2047, 12)
        camera.keys = [ViewportKey.e]
        XCTAssertTrue(camera.advance(seconds: 0.05, time: 1, fast: false))
        let high = camera.position
        XCTAssertGreaterThan(high.y, 2048)
        XCTAssertEqual(CameraCoordinates.destination("100", axis: 0, position: high), SIMD3(100, high.y, high.z))
        XCTAssertEqual(CameraCoordinates.destination("200", axis: 2, position: high), SIMD3(high.x, high.y, 200))
        XCTAssertNil(CameraCoordinates.destination("30000001", axis: 2, position: high))
        XCTAssertNil(CameraCoordinates.destination("2048", axis: 1, position: high))
        XCTAssertNil(CameraCoordinates.destination("100", axis: 0, position: SIMD3(42, .infinity, 12)))
    }
}
