import Document
import Editing
import Formats
import Meshing
import TestSupport
import DataEditing
import WorldFiles
import WorldModel
import XCTest
@testable import Shell

@MainActor final class AutomaticSavingTests: XCTestCase {
    func testCompletedEditUndoAndRedoWriteTheSameDocumentWithoutLosingHistory() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.application.automaticallySavesEdits = true
        let point = BlockPosition(x: 1,y: 0,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: glass,id: id) }
        await editing.waitForAction(); await session.waitForAutomaticSaving()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point),glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.canUndo)
        editing.undo(); await editing.waitForAction(); await session.waitForAutomaticSaving()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point)?.name,"minecraft:stone")
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.canRedo)
        editing.redo(); await editing.waitForAction(); await session.waitForAutomaticSaving()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point),glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testAcceptedEditIsSavedWhileOtherObjectFieldsRemainUnapplied() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),chest = BlockPosition(x: 5,y: 1,z: 5)
        session.application.automaticallySavesEdits = true
        editing.choose(chest,extending: false); await editing.waitForSelection()
        session.openDataEditor(); await editing.waitForDataChange()
        let pending = try SNBT.encode(NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT),with: .long(200)))
        editing.objectModel.objectNBT = pending
        session.closeDataEditor()
        let point = BlockPosition(x: 1,y: 0,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: glass,id: id) }
        await editing.waitForAction(); await session.waitForAutomaticSaving()
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(point),glass)
        XCTAssertEqual(saved.objects.first { $0.position == chest }?.data["CustomChest"],.long(99))
        XCTAssertEqual(editing.objectModel.objectNBT,pending)
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.undo(); await editing.waitForAction(); await session.waitForAutomaticSaving()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point)?.name,"minecraft:stone")
        XCTAssertEqual(editing.objectModel.objectNBT,pending)
        await session.shutdown()
    }

    func testAutomaticSaveFailureKeepsTheEditAndAllowsExplicitRetry() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),original = try Data(contentsOf: fixture.file)
        session.application.automaticallySavesEdits = true
        try FileManager.default.removeItem(at: fixture.file)
        let point = BlockPosition(x: 1,y: 0,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: glass,id: id) }
        await editing.waitForAction(); await session.waitForAutomaticSaving()
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertNotNil(editing.saveNotice)
        XCTAssertTrue(editing.statusModel.canUndo)
        try original.write(to: fixture.file)
        editing.save(); await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point),glass)
        XCTAssertFalse(editing.statusModel.isDirty)
        await session.shutdown()
    }

    func testVirtualStructureStaysInMemoryUntilItsFirstExplicitSave() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session,bytes = try Data(contentsOf: fixture.file)
        root.application.automaticallySavesEdits = true
        root.workshop.createEmpty(); await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor),editing = try XCTUnwrap(child.editing)
        let source = try XCTUnwrap(editing.structure).file
        editing.perform { document,id in try await document.fill(BlockSelection(.zero,.zero),with: BlockState(name: "minecraft:stone",properties: [:]),id: id) }
        await editing.waitForAction(); await child.waitForAutomaticSaving()
        XCTAssertTrue(editing.isNewStructure)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await root.shutdown()
    }

    func testAcceptedPlayerMoveAndHistoryAreSavedWithoutWritingTheWorldDocument() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let profile = try PlayerSaveScenario(nested: false); defer { profile.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),bytes = try Data(contentsOf: fixture.file)
        session.players.world = profile.player.world
        _ = await session.players.reload()
        let chosen = await session.players.choose(profile.player.id)
        XCTAssertTrue(chosen)
        session.application.automaticallySavesEdits = true
        let destination = PlayerDestination(position: SIMD3(40.25,80.5,-20.75),dimension: profile.player.dimension)
        let expectedBefore = session.players.text
        let expectedAfter = try SNBT.encode(PlayerSupport.move(SNBT.decode(expectedBefore).preservingEmptyListTypes(from: profile.player.player),to: destination))
        let moved = await session.applyPlayerSupport(.move(destination),id: profile.player.id)
        XCTAssertTrue(moved)
        let saved = try XCTUnwrap(PlayerStorage.list(profile.world).first)
        XCTAssertEqual(saved.position,destination.position)
        XCTAssertEqual(session.players.text,expectedAfter)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        editing.undo(); await editing.waitForAction()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.position,profile.player.position,editing.statusModel.message+" · "+session.players.status)
        XCTAssertEqual(session.players.text,expectedBefore)
        editing.redo(); await editing.waitForAction()
        XCTAssertEqual(try PlayerStorage.list(profile.world).first?.position,destination.position)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }

    func testCameraAnglesUseTwoDegreesWithoutMovingOrClampingAnInvalidPitch() {
        XCTAssertEqual(CameraCoordinates.rotation("541",axis: 0,yaw: 0,pitch: 12),SIMD2(-179,12))
        XCTAssertEqual(CameraCoordinates.rotation("−24,5",axis: 1,yaw: 73,pitch: 0),SIMD2(73,-24.5))
        for text in ["NaN","inf","91","-90.1",""] { XCTAssertNil(CameraCoordinates.rotation(text,axis: 1,yaw: 0,pitch: 0)) }
        XCTAssertNil(CameraCoordinates.rotation("10",axis: 2,yaw: 0,pitch: 0))
    }

    func testCameraDestinationChangesOnlyOneAxisAndRejectsInvalidNumbers() {
        let position = SIMD3<Double>(-184.25,104.125,145.5)
        XCTAssertEqual(CameraCoordinates.destination("−642,75",axis: 0,position: position),SIMD3(-642.75,104.125,145.5))
        XCTAssertEqual(CameraCoordinates.destination("77",axis: 1,position: position),SIMD3(-184.25,77,145.5))
        for text in ["nan","inf","30000001","", "1e1000"] {
            XCTAssertNil(CameraCoordinates.destination(text,axis: 0,position: position))
        }
        XCTAssertNil(CameraCoordinates.destination("2048",axis: 1,position: position))
        XCTAssertNotNil(CameraCoordinates.destination("-2048",axis: 1,position: position))
    }
}
