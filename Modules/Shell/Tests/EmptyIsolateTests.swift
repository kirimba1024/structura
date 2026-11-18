import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EmptyIsolateTests: XCTestCase {
    func testEmptyEntryBuildUndoAndReturnKeepBothDocumentsAndCameras() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        source.clear()
        let revision = source.documentRevision
        let camera = root.cameraPresentation
        let bytes = try Data(contentsOf: fixture.file)
        XCTAssertNil(root.isolateWorkspaceUnavailable)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertNil(editing.selection)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        let empty = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        XCTAssertEqual(empty.size, SIMD3(8, 8, 8))
        XCTAssertTrue(empty.indices.allSatisfy { empty.palette[Int($0)].isAir })
        XCTAssertTrue(empty.entities?.isEmpty ?? true)
        room.choosePointerTool(.paint)
        XCTAssertTrue(root.workshop.activeEditor === room)
        XCTAssertTrue(room.paintCatalogShown)
        editing.brushModel.brushRadius = 0
        editing.brushModel.placeBlocks = true
        editing.materialModel.blockIdentifier = "minecraft:gold_block"
        editing.setApplyImmediately(false)
        let ray = BlockRay(origin: SIMD3(2.5, 5, 3.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        let point = BlockPosition(x: 2, y: 0, z: 3)
        let placed = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(placed.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(undone.state(.zero), .air)
        editing.redo()
        await editing.waitForAction()
        editing.select(BlockSelection(point, point))
        room.camera.position = SIMD3(12, 7, -5)
        let localCamera = room.cameraPresentation
        let selection = editing.selection
        room.showWorld()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertEqual(root.cameraPresentation, camera)
        XCTAssertEqual(source.documentRevision, revision)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        XCTAssertTrue(root.workshop.activeEditor === room)
        XCTAssertEqual(room.cameraPresentation, localCamera)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(editing.structure).file.path))
        await root.shutdown()
    }

    func testClipboardAndImportUseTheEmptyRoomWithoutChangingTheirSources() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        source.retainClipboard(fixture.value)
        source.clear()
        let bytes = try Data(contentsOf: fixture.file)
        let revision = source.documentRevision
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(room.editing)
        XCTAssertEqual(editing.clipboard?.size, fixture.value.size)
        room.pasteClipboard()
        XCTAssertTrue(root.workshop.activeEditor === room)
        XCTAssertTrue(room.paintCatalogShown)
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(editing.paintClipboard?.size, fixture.value.size)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(room.cancelGhost())
        room.importClipboard(from: fixture.file)
        await editing.settleCurrentAction()
        XCTAssertTrue(root.workshop.activeEditor === room)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.clipboard?.size, fixture.value.size)
        XCTAssertFalse(room.cancelGhost())
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(source.documentRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testExplicitEntityCopyKeepsOnlyTheSelectedInstanceAndItsTypedFields() async throws {
        try await checkEntityCopy(identifier: "minecraft:ender_dragon")
    }

    func testGhastCopyHasEmptyVoxelSpaceWithoutCopyingSurroundingBlocks() async throws {
        try await checkEntityCopy(identifier: "minecraft:ghast")
    }

    func testItemCopyHasEmptyVoxelSpaceWithoutCopyingSurroundingBlocks() async throws {
        try await checkEntityCopy(identifier: "minecraft:item")
    }

    func testOpeningAnExistingSmallStructureKeepsItsSavedExtent() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let file = fixture.root.appendingPathComponent("small.nbt")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 3, 4), palette: [.air], indices: Array(repeating: 0, count: 24), objects: [])
        try StructureFormat.write(value, to: file)
        let bytes = try Data(contentsOf: file)
        await fixture.open()
        try await fixture.session.workshop.openForEditing(file)
        let editing = try XCTUnwrap(fixture.session.workshop.activeEditor?.editing)
        XCTAssertEqual(editing.documentBounds, value.selection(at: .zero))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await fixture.session.shutdown()
    }

    private func checkEntityCopy(identifier: String) async throws {
        let fixture = try EditorFeedbackFixture(entityID: identifier)
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).last)
        source.select(entity)
        await source.waitForSelection()
        let revision = source.documentRevision
        let bytes = try Data(contentsOf: fixture.file)
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(room.editing)
        let local = try XCTUnwrap(copy.selectedEntity)
        XCTAssertEqual(local.id, entity.id)
        XCTAssertEqual(local.data["CustomCow"], .long(42))
        XCTAssertEqual(local.data["UUID"], entity.data["UUID"])
        XCTAssertEqual(local.position.x.truncatingRemainder(dividingBy: 1), entity.position.x.truncatingRemainder(dividingBy: 1), accuracy: 0.00001)
        XCTAssertEqual(local.position.z.truncatingRemainder(dividingBy: 1), entity.position.z.truncatingRemainder(dividingBy: 1), accuracy: 0.00001)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.entities?.count, 1)
        XCTAssertEqual(value.size, SIMD3(8, 8, 8))
        XCTAssertTrue(value.indices.allSatisfy { $0 == BlockClipboard.omitted || value.palette[Int($0)].isAir })
        let container = try XCTUnwrap(copy.structure).clipboard
        XCTAssertEqual(container.size, SIMD3(8, 8, 8))
        XCTAssertEqual(container.palette, [.air])
        XCTAssertTrue(container.indices.allSatisfy { $0 == 0 })
        XCTAssertTrue(container.objects.isEmpty)
        XCTAssertEqual(source.selectedEntity, entity)
        XCTAssertEqual(source.documentRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }
}
