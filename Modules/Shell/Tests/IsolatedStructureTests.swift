import Analysis
import Assets
import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class IsolatedStructureTests: XCTestCase {
    func testWorldCopyHasCompleteFacesAndOwnsPaintEraseBoatUndoAndSave() async throws {
        let world = try makeTestWorld(block: "minecraft:grass_block")
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"DayTime":.long(6000)])])
        try Deflater.encode(NBTWriter.encode(level),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let file = world.appendingPathComponent("region/r.0.0.mca"),bytes = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",world.appendingPathComponent("logs").path]))
        session.open(world,preparedMaterials: try TestResources.materials()); await session.waitForOpening()
        let original = try XCTUnwrap(session.editing,session.details)
        let point = BlockPosition(x: 10,y: 4,z: 4),selection = BlockSelection(point,point)
        original.select(selection)
        let before = try await original.document.readSelection(selection),camera = session.cameraPresentation
        let revision = await original.document.revision
        session.isolateSelection(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(copy.document === original.document)
        XCTAssertNotNil(copy.structure); XCTAssertTrue(copy.isNewStructure)
        XCTAssertNil(copy.isolation); XCTAssertNil(original.isolation)
        XCTAssertNil(child.players.world)
        XCTAssertEqual(copy.documentBounds,BlockSelection(.zero,.zero))
        copy.projections.shown = true; copy.projections.mode = .model
        await copy.projections.waitUntilIdle()
        XCTAssertEqual(copy.projections.model?.faces,6,"All faces must be rebuilt without the original world's neighbors")
        let context = WorkspaceDocumentContext(session: child,editing: copy)
        XCTAssertEqual(context.title,"Structure · New draft")
        XCTAssertTrue(context.explanation.contains("separate structure"))

        copy.chooseMaterial("minecraft:gold_block"); copy.choosePointerTool(.paint); copy.setApplyImmediately(true)
        copy.brushModel.placeBlocks = true; copy.brushModel.planeY = 0
        let target = BlockPosition(x: 1,y: 0,z: 0),ray = BlockRay(origin: SIMD3(1.5,8,0.5),direction: SIMD3(0,-1,0))
        copy.beginStroke(ray); copy.releaseStroke(ray)
        await copy.waitForStroke(); await copy.waitForAction()
        let painted = try await copy.document.readSelection(BlockSelection(target,target))
        XCTAssertEqual(painted.state(.zero)?.name,"minecraft:gold_block",copy.statusModel.message)
        copy.choosePointerTool(.erase)
        let erase = BlockRay(origin: SIMD3(0.5,8,0.5),direction: SIMD3(0,-1,0))
        copy.beginStroke(erase); copy.releaseStroke(erase)
        await copy.waitForStroke(); await copy.waitForAction()
        let erased = try await copy.document.readSelection(BlockSelection(.zero,.zero))
        XCTAssertEqual(erased.state(.zero),.air)
        copy.undo(); await copy.waitForAction()
        let restored = try await copy.document.readSelection(BlockSelection(.zero,.zero))
        XCTAssertEqual(restored.state(.zero),before.state(.zero))

        child.choosePaletteTab(.entities); child.choosePalette("minecraft:boat",kind: .entity)
        await child.palettePlacement.wait()
        XCTAssertTrue(copy.isStamping,copy.statusModel.message)
        for _ in 0..<4 { copy.trackPlacement(ray) }
        await copy.placement.waitForTracking(); await copy.previewWork.wait()
        let hovered = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertTrue(hovered.entities?.isEmpty != false)
        copy.stamp(ray)
        await copy.placement.waitForStamping(); await copy.waitForAction()
        for _ in 0..<4 { copy.stamp(ray,spaced: true) }
        await copy.placement.waitForStamping(); await copy.waitForAction()
        let stamped = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(stamped.entities?.count,1)
        XCTAssertEqual(stamped.entities?.first?["id"],.string("minecraft:boat"))
        copy.undo(); await copy.waitForAction()
        let undone = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertTrue(undone.entities?.isEmpty != false)
        copy.placement.stopStamping()

        let savedFile = world.appendingPathComponent("isolated.nbt")
        try await copy.saveAccepted(destination: savedFile)
        let saved = try StructureFormat.read(savedFile)
        XCTAssertEqual(saved.state(target)?.name,"minecraft:gold_block")
        XCTAssertEqual(saved.state(.zero),before.state(.zero))
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(session.cameraPresentation,camera)
        XCTAssertEqual(original.selection,selection)
        let after = try await original.document.readSelection(selection),history = await original.document.history()
        let afterRevision = await original.document.revision
        XCTAssertEqual(after.size,before.size)
        XCTAssertEqual(after.palette,before.palette)
        XCTAssertEqual(after.indices,before.indices)
        XCTAssertEqual(after.objects,before.objects)
        XCTAssertEqual(after.entities,before.entities)
        XCTAssertEqual(afterRevision,revision)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(original.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: file),bytes)
        session.openStructure()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertEqual(copy.structure?.file,savedFile)
        await session.shutdown()
    }

    func testReturningOrChangingTheSelectionRejectsThePendingCopy() async throws {
        for returning in [true,false] {
            let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session,editing = try XCTUnwrap(session.editing)
            editing.select(try XCTUnwrap(editing.documentBounds))
            session.isolateSelection()
            if returning { session.workshop.returnToDocument() }
            else { editing.choose(.zero,extending: false) }
            await session.workshop.waitUntilReady()
            XCTAssertNil(session.workshop.activeEditor)
            XCTAssertNil(session.workshop.editor)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            await session.shutdown()
        }
    }
}
