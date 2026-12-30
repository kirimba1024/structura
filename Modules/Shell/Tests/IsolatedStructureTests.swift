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

@MainActor final class IsolatedStructureTests: XCTestCase {
    func testIsolatingAnUnsavedMainStructurePreservesItsSourceAndReturnAddress() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let workshop = root.workshop
        let sourceFile = fixture.root.appendingPathComponent("Unsaved source.nbt")
        root.open(
            sourceFile, preparedMaterials: root.editing?.exportMaterials, newStructure: true,
            preparedStructure: try StructureSource(value: fixture.value, file: sourceFile))
        await root.waitForOpening()
        let source = root
        let editing = try XCTUnwrap(source.editing)
        let point = BlockPosition(x: 2, y: 0, z: 2)
        let selection = BlockSelection(point, point)
        editing.perform { document, id in try await document.fill(selection, with: .init(name: "minecraft:gold_block", properties: [:]), id: id) }
        await editing.waitForAction()
        editing.select(selection)
        await editing.waitForSelection()
        let camera = AsyncTestCheckpoint(source.cameraPresentation)
        let revision = editing.documentRevision
        let history = editing.statusModel.history
        source.isolateSelection()
        await workshop.waitUntilReady()
        let child = try XCTUnwrap(workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(child === source)
        XCTAssertFalse(source.closing)
        XCTAssertTrue(source.editing === editing)
        XCTAssertTrue(copy.isNewStructure)
        XCTAssertEqual(copy.documentBounds, BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        let captured = try await copy.document.readSelection(SelectionRequest(selection: BlockSelection(.zero, .zero)))
        XCTAssertEqual(captured.value.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertTrue(workshop.isolationReturnDocument === source)
        XCTAssertEqual(workshop.documents.count, 1)
        let local = BlockSelection(.zero, .zero)
        let beforeClear = copy.statusModel.history.cursor
        copy.perform { document, id in try await document.fill(local, with: .air, id: id) }
        await copy.waitForAction()
        try await copy.saveAccepted(destination: fixture.root.appendingPathComponent("isolated.nbt"))
        child.choosePointerTool(.paint)
        XCTAssertTrue(workshop.activeEditor === child)
        XCTAssertEqual(child.selectedPointerTool, .paint)
        child.escapeWorkspace()
        XCTAssertTrue(workshop.activeEditor === child)
        XCTAssertEqual(child.selectedPointerTool, .select)
        child.escapeWorkspace()
        XCTAssertTrue(workshop.activeEditor === child)
        child.showWorld()
        XCTAssertNil(workshop.activeEditor)
        XCTAssertEqual(source.editorMode, .select)
        XCTAssertEqual(source.cameraPresentation, camera.value)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceFile.path))
        workshop.resume(child)
        XCTAssertTrue(workshop.activeEditor === child)
        copy.restoreHistory(to: beforeClear)
        await copy.waitForAction()
        let restored = try await copy.document.readSelection(SelectionRequest(selection: local))
        XCTAssertEqual(restored.value.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertEqual(editing.documentRevision, revision)
        await root.shutdown()
    }

    func testWorldIsolationOwnsItsApplyHistoryAndExplicitStructureSave() async throws {
        let world = try makeTestWorld(block: "minecraft:grass_block")
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "DayTime": .long(6000)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let file = world.appendingPathComponent("region/r.0.0.mca")
        let bytes = try Data(contentsOf: file)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let original = try XCTUnwrap(session.editing)
        let document = original.document
        let point = BlockPosition(x: 10, y: 4, z: 4)
        let selection = BlockSelection(point, point)
        original.select(selection)
        let before = AsyncTestCheckpoint(try await document.readSelection(selection))
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        let revision = original.documentRevision
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertFalse(copy.document === document)
        XCTAssertEqual(session.worldDayTime, 6000)
        XCTAssertNil(child.worldDayTime)
        XCTAssertEqual(child.sceneDimension, "")
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(copy.documentBounds, BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        XCTAssertTrue(copy.isNewStructure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(copy.structure).file.path))
        let proposal = AsyncTestCheckpoint(
            EditProposal.edit(
                RegionEdit(selection: BlockSelection(.zero, .zero), state: .init(name: "minecraft:gold_block", properties: [:])), label: "Fill"))
        copy.submit(proposal.value, immediately: false)
        await copy.previewWork.wait()
        copy.cancel()
        let rejected = AsyncTestCheckpoint(try await copy.document.readSelection(BlockSelection(.zero, .zero)))
        XCTAssertEqual(rejected.value.state(.zero), before.value.state(.zero))
        copy.submit(proposal.value, immediately: false)
        await copy.previewWork.wait()
        copy.apply()
        await copy.waitForAction()
        let appliedHistory = await copy.document.history()
        XCTAssertEqual(appliedHistory.entries.count, 1)
        copy.undo()
        await copy.waitForAction()
        let undone = AsyncTestCheckpoint(try await copy.document.readSelection(BlockSelection(.zero, .zero)))
        XCTAssertEqual(undone.value.state(.zero), before.value.state(.zero))
        copy.redo()
        await copy.waitForAction()
        let output = world.appendingPathComponent("Isolated.nbt")
        try await copy.saveAccepted(destination: output)
        XCTAssertEqual(try StructureFormat.read(output).state(.zero)?.name, "minecraft:gold_block")
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertEqual(session.cameraPresentation, camera.value)
        XCTAssertEqual(original.documentRevision, revision)
        let sourceHistory = await document.history()
        XCTAssertTrue(sourceHistory.entries.isEmpty)
        XCTAssertFalse(original.statusModel.isDirty)
        let unchanged = AsyncTestCheckpoint(try await document.readSelection(selection))
        XCTAssertEqual(unchanged.value.state(.zero), before.value.state(.zero))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await session.shutdown()
    }

    func testTwentyIsolateReturnCyclesKeepTheIndependentWorkAndSourcePendingFields() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let original = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        original.choose(point, extending: false)
        await original.waitForSelection()
        original.inspectBlock(reload: false)
        await original.waitForDataChange()
        guard case .compound(var fields) = try SNBT.decode(original.objectModel.objectNBT) else { return XCTFail("Expected chest data") }
        fields["CustomChest"] = .long(123)
        original.objectModel.objectNBT = try SNBT.encode(.compound(fields))
        let input = original.objectModel.objectNBT
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        let captured = AsyncTestCheckpoint(try await copy.document.readSelection(BlockSelection(.zero, .zero)))
        XCTAssertEqual(captured.value.objects.first?.data["CustomChest"], .long(123))
        for cycle in 1...20 {
            XCTAssertTrue(session.workshop.activeEditor === child)
            child.openMap(.north)
            XCTAssertFalse(child.maps.shown)
            copy.select(BlockSelection(.zero, .zero))
            await copy.waitForSelection()
            XCTAssertTrue(child.hasSelection)
            child.escapeWorkspace()
            XCTAssertFalse(child.hasSelection)
            XCTAssertFalse(child.exit.confirmationShown)
            XCTAssertTrue(session.workshop.activeEditor === child)
            child.showWorld()
            XCTAssertNil(session.workshop.activeEditor)
            XCTAssertEqual(session.cameraPresentation, camera.value)
            XCTAssertEqual(original.objectModel.objectNBT, input)
            session.showIsolate()
            XCTAssertTrue(session.workshop.activeEditor === child, "Return \(cycle): \(session.roomSwitchUnavailable ?? "room unavailable")")
            XCTAssertTrue(child.editing === copy)
        }
        XCTAssertFalse(copy.document === original.document)
        XCTAssertEqual(session.application.documentSessions.count, 2)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testMainModeAndSelectionChangeRejectLateCapture() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 2)))
        session.isolateSelection()
        session.choosePointerTool(.paint)
        await session.workshop.waitUntilReady()
        XCTAssertEqual(session.editorMode, .paint)
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(session.workshop.editor)
        session.choosePointerTool(.select)
        session.isolateSelection()
        let point = BlockPosition(x: 4, y: 0, z: 4)
        editing.choose(point, extending: false)
        await session.workshop.waitUntilReady()
        XCTAssertNil(session.workshop.editor)
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let copy = try XCTUnwrap(session.workshop.activeEditor?.editing)
        XCTAssertFalse(copy.document === editing.document)
        XCTAssertEqual(copy.documentBounds, BlockSelection(.zero, .init(x: 7, y: 7, z: 7)))
        XCTAssertFalse(editing.hasUnsavedChanges)
        await session.shutdown()
    }

    func testVirtualSelectionBecomesAnIndependentLocalDocumentWithoutWritingAFile() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let revision = editing.documentRevision
        let bytes = try Data(contentsOf: fixture.file)
        editing.showVirtual(fixture.value, name: "Clipboard")
        let virtual = try XCTUnwrap(editing.virtualStructure)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(copy.documentBounds?.lower, .zero)
        XCTAssertFalse(copy.document === editing.document)
        XCTAssertTrue(copy.isNewStructure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(copy.structure).file.path))
        child.escapeWorkspace()
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertEqual(editing.virtualStructure?.id, virtual.id)
        XCTAssertEqual(editing.documentRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }
}
