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
    func testWorldIsolationKeepsOneSourceApplyRejectHistoryAndExplicitSave() async throws {
        let world = try makeTestWorld(block: "minecraft:grass_block")
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"DayTime":.long(6000)])])
        try Deflater.encode(NBTWriter.encode(level),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let file = world.appendingPathComponent("region/r.0.0.mca"),bytes = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(world,preparedMaterials: try TestResources.materials()); await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing),document = editing.document
        let point = BlockPosition(x: 10,y: 4,z: 4),selection = BlockSelection(point,point)
        editing.select(selection)
        let before = try await document.readSelection(selection),camera = AsyncTestCheckpoint(session.cameraPresentation)
        session.isolateSelection(); await editing.isolationWork.wait()
        XCTAssertTrue(session.editing === editing)
        XCTAssertEqual(session.application.documentSessions.count,1)
        XCTAssertNil(session.workshop.editor)
        XCTAssertEqual(editing.isolation,selection)
        XCTAssertNotNil(editing.isolatedTerrain,editing.statusModel.message)
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.model?.faces,6)
        let proposal = EditProposal.edit(RegionEdit(selection: selection,state: .init(name: "minecraft:gold_block",properties: [:])),label: "Fill")
        editing.submit(proposal,immediately: false); await editing.previewWork.wait()
        editing.cancel()
        let rejected = try await document.readSelection(selection)
        XCTAssertEqual(rejected.state(.zero),before.state(.zero))
        editing.submit(proposal,immediately: false); await editing.previewWork.wait()
        editing.apply(); await editing.waitForAction()
        let applied = try await document.readSelection(selection)
        XCTAssertEqual(applied.state(.zero)?.name,"minecraft:gold_block")
        XCTAssertEqual(try Data(contentsOf: file),bytes)
        session.showWorld()
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(session.cameraPresentation,camera.value)
        XCTAssertTrue(session.editing?.document === document)
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        let undone = try await document.readSelection(selection)
        XCTAssertEqual(undone.state(.zero),before.state(.zero))
        editing.redo(); await editing.waitForAction()
        try await editing.saveAccepted()
        session.open(world,preparedMaterials: editing.exportMaterials); await session.waitForOpening()
        let reopened = try await XCTUnwrap(session.editing).document.readSelection(selection)
        XCTAssertEqual(reopened.state(.zero)?.name,"minecraft:gold_block")
        await session.shutdown()
    }

    func testTwentyIsolationMapReturnCyclesKeepTheSameOwnerAndPendingFields() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),document = editing.document
        let bytes = try Data(contentsOf: fixture.file),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.waitForSelection()
        editing.inspectBlock(reload: false); await editing.waitForAction()
        editing.objectModel.objectNBT = "{CustomChest: 123L}"
        let saved = AsyncTestCheckpoint((input: editing.objectModel.objectNBT,camera: session.cameraPresentation))
        for _ in 0..<20 {
            session.isolateSelection(); await editing.isolationWork.wait()
            XCTAssertEqual(editing.isolation,BlockSelection(point,point))
            XCTAssertTrue(session.editing === editing)
            XCTAssertEqual(session.application.documentSessions.count,1)
            session.openMap(.north); session.escapeWorkspace(); session.escapeWorkspace()
            await editing.isolationWork.wait()
            XCTAssertNil(editing.isolatedTerrain)
            XCTAssertNil(editing.isolation)
            XCTAssertEqual(session.cameraPresentation,saved.value.camera)
            XCTAssertEqual(editing.objectModel.objectNBT,saved.value.input)
        }
        XCTAssertTrue(session.editing?.document === document)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertNil(session.workshop.editor)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }

    func testReturnAndSelectionChangeRejectLateIsolationGeometry() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero,.init(x: 2,y: 0,z: 2)))
        session.isolateSelection()
        session.showWorld()
        await editing.isolationWork.wait()
        XCTAssertNil(editing.isolation); XCTAssertNil(editing.isolatedTerrain)
        session.isolateSelection()
        let point = BlockPosition(x: 4,y: 0,z: 4)
        editing.choose(point,extending: false)
        await editing.isolationWork.wait()
        XCTAssertEqual(editing.isolation,BlockSelection(point,point))
        XCTAssertEqual(editing.isolationMask?.source,editing.selection)
        XCTAssertNil(session.workshop.editor)
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testVirtualSelectionExpandsItsCurrentResultWithoutOpeningOrChangingADocument() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let revision = editing.documentRevision,bytes = try Data(contentsOf: fixture.file)
        editing.showVirtual(fixture.value,name: "Clipboard")
        let virtual = try XCTUnwrap(editing.virtualStructure)
        session.isolateSelection(expanded: true); await editing.projections.waitUntilIdle()
        XCTAssertTrue(session.modelStudyShown)
        XCTAssertEqual(editing.virtualStructure?.id,virtual.id)
        XCTAssertNotNil(editing.projections.model)
        XCTAssertNil(editing.isolation)
        XCTAssertNil(session.workshop.editor)
        session.escapeWorkspace()
        XCTAssertFalse(session.modelStudyShown)
        XCTAssertEqual(editing.virtualStructure?.id,virtual.id)
        XCTAssertEqual(editing.documentRevision,revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }
}
