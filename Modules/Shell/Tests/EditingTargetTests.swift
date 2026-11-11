import Document
import Editing
import Formats
import MapsCore
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class EditingTargetTests: XCTestCase {
    func testFoliageSelectionMaskKeepsCropsNBTUnknownAndEntitiesThroughUndoAndSave() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        let document = editing.document
        editing.select(fixture.bounds)
        editing.selectionModel.shape = .floor
        editing.selectionModel.thickness = 2
        editing.selectedCells = Set([0, 2, 3].map { fixture.origin + BlockPosition(x: $0, y: 1, z: 0) })
        editing.removeFoliage()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        let before = try await document.readSelection(fixture.bounds)
        XCTAssertEqual(before.state(.init(x: 0, y: 1, z: 0)), fixture.leaves)
        editing.apply()
        await editing.waitForAction()
        let cleared = try await document.readSelection(fixture.bounds)
        XCTAssertEqual(cleared.state(.init(x: 0, y: 1, z: 0)), BlockState.air)
        XCTAssertEqual(cleared.state(.init(x: 1, y: 1, z: 0)), fixture.leaves)
        XCTAssertEqual(cleared.state(.init(x: 2, y: 1, z: 0))?.name, "minecraft:wheat")
        XCTAssertEqual(cleared.state(.init(x: 3, y: 1, z: 0)), fixture.leaves)
        XCTAssertNil(cleared.state(.init(x: 4, y: 0, z: 0)))
        XCTAssertEqual(cleared.objects, before.objects)
        XCTAssertEqual(cleared.entities, before.entities)
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.readSelection(fixture.bounds)
        XCTAssertEqual(undone.indices, before.indices)
        XCTAssertEqual(undone.objects, before.objects)
        let status = await document.status()
        XCTAssertFalse(status.canUndo)
        editing.redo()
        await editing.waitForAction()
        try await editing.saveAccepted()
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(.init(x: 0, y: 1, z: 0)), BlockState.air)
        XCTAssertEqual(saved.objects, cleared.objects)
        XCTAssertEqual(saved.entities, cleared.entities)
        await editing.finish()
    }

    func testMaterialLayerUsesWorldHeightAndMaskWithoutMovingOrCopyingEntities() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        fixture.configureMaterialLayer(editing)
        try await fixture.captureOriginal(editing.document)
        editing.changeGroundLayer(erase: false)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        XCTAssertTrue(editing.statusModel.message.contains("2 protected"), editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        try await fixture.verifyMaterialLayer(editing.document)
        editing.undo()
        await editing.waitForAction()
        try await fixture.verifyMaterialUndo(editing.document)
        await editing.finish()
    }

    func testVirtualCleanupAndMaterialLayerKeepOwnershipOriginAndAllContents() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        editing.select(fixture.bounds)
        editing.showVirtual(fixture.value, name: "Garden", origin: fixture.origin)
        editing.removeFoliage()
        XCTAssertTrue(editing.preparing)
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
        XCTAssertFalse(editing.fileBusy)
        await editing.waitForAction()
        let cleared = try XCTUnwrap(editing.virtualStructure)
        XCTAssertEqual(cleared.name, "Garden")
        XCTAssertEqual(cleared.origin, fixture.origin)
        XCTAssertEqual(cleared.value.objects, fixture.value.objects)
        XCTAssertEqual(cleared.value.entities, fixture.value.entities)
        editing.groundModel.layerMinimum = fixture.origin.y
        editing.groundModel.layerMaximum = fixture.origin.y
        editing.groundModel.layerFilter = "dirt"
        editing.changeGroundLayer(erase: true)
        await editing.waitForAction()
        let changed = try XCTUnwrap(editing.virtualStructure)
        XCTAssertEqual(changed.name, "Garden")
        XCTAssertEqual(changed.origin, fixture.origin)
        XCTAssertEqual(changed.value.state(.zero), BlockState.air)
        XCTAssertNil(changed.value.state(.init(x: 4, y: 0, z: 0)))
        XCTAssertEqual(changed.value.objects, fixture.value.objects)
        XCTAssertEqual(changed.value.entities, fixture.value.entities)
        XCTAssertNil(editing.preview)
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        let original = try StructureFormat.read(fixture.file)
        XCTAssertEqual(original.state(.zero), fixture.dirt)
        await editing.finish()
    }

    func testGroundCopyWithoutOriginUsesLocalHeightDespiteWorldSelection() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        editing.select(fixture.bounds)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [stone], indices: [0, 0, 0], objects: [])
        editing.showVirtual(value, name: "Local")
        let id = try XCTUnwrap(editing.virtualStructure?.id)
        editing.groundModel.groundKeep = "stone & y=0..0"
        editing.groundModel.groundRemove = "stone"
        editing.removeGround()
        await editing.waitForAction()
        let result = try XCTUnwrap(editing.virtualStructure)
        XCTAssertNotEqual(result.id, id, editing.statusModel.message)
        XCTAssertNil(result.origin)
        XCTAssertEqual(result.name, "Local")
        XCTAssertEqual(result.value.indices, value.indices)
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        await editing.finish()
    }

    func testGroundSeparationFromMaskedSelectionCreatesCopyWithoutAcceptingWorldEdit() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        editing.select(fixture.bounds)
        editing.selectionModel.shape = .floor
        editing.groundModel.groundKeep = "dirt & y=-4..-4"
        editing.removeGround()
        await editing.waitForAction()
        let result = try XCTUnwrap(editing.virtualStructure, editing.statusModel.message)
        XCTAssertEqual(result.origin, fixture.origin)
        XCTAssertEqual(result.value.state(.zero), fixture.dirt)
        XCTAssertNil(result.value.state(.init(x: 0, y: 1, z: 0)))
        XCTAssertTrue(result.value.objects.isEmpty)
        XCTAssertNil(result.value.entities)
        XCTAssertNil(editing.preview)
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        await editing.finish()
    }

    func testGroundRemovalEditsTheStructureWithPreviewSaveAndUndoInsteadOfCreatingAVirtualCopy() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        let editing = try await fixture.editor()
        editing.setApplyImmediately(false)
        editing.select(fixture.bounds)
        editing.groundModel.groundRemove = "dirt"
        let original = try await editing.document.readSelection(SelectionRequest(selection: fixture.bounds))
        editing.removeGround(asCopy: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.virtualStructure)
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        let before = try await editing.document.readSelection(SelectionRequest(selection: fixture.bounds))
        XCTAssertEqual(before.value.state(.zero), fixture.dirt)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        editing.apply()
        await editing.waitForAction()
        let after = try await editing.document.readSelection(SelectionRequest(selection: fixture.bounds))
        XCTAssertEqual(after.value.state(.zero), .air)
        XCTAssertEqual(after.value.objects, original.value.objects)
        XCTAssertEqual(after.value.entities, original.value.entities)
        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertNotEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertEqual(try StructureSource(file: fixture.file).bounds.lower, fixture.origin)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(SelectionRequest(selection: fixture.bounds))
        XCTAssertEqual(restored.value.state(.zero), fixture.dirt)
        XCTAssertEqual(restored.value.objects, original.value.objects)
        XCTAssertEqual(restored.value.entities, original.value.entities)
        await editing.finish()
    }

    func testShapeCleanupHasItsOwnFillAndShrinkIgnoresTheUnusedMaterial() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        editing.setApplyImmediately(false)
        editing.select(fixture.bounds)
        editing.materialModel.blockIdentifier = "invalid["
        editing.groundModel.shapeMaterial = "minecraft:gold_block"
        editing.proposeMorphology(dilate: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        let edits = try XCTUnwrap(editing.preview).validatedEdits()
        XCTAssertTrue(edits.contains { $0.clipboard?.palette.contains { $0.name == "minecraft:gold_block" } == true })
        editing.cancel()
        editing.groundModel.shapeMaterial = "unused["
        editing.proposeMorphology(dilate: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "invalid[")
        XCTAssertEqual(editing.groundModel.shapeMaterial, "unused[")
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        await editing.finish()
    }

    func testCancellingVirtualCalculationReturnsBeforeWorkerAndKeepsNextTarget() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        editing.showVirtual(fixture.value, name: "First")
        let started = expectation(description: "Virtual calculation started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        var delivered = false
        editing.prepareTarget("First cleanup") { value, _, check in
            started.fulfill()
            release.wait()
            try check()
            return value
        } receive: { _, _ in
            delivered = true
        }
        await fulfillment(of: [started], timeout: 5)
        editing.cancel()
        await editing.waitForAction()
        XCTAssertFalse(editing.busy)
        XCTAssertFalse(delivered)
        XCTAssertEqual(editing.statusModel.message, "First cleanup cancelled")
        editing.showVirtual(fixture.value, name: "Second", origin: fixture.origin)
        editing.removeFoliage()
        release.signal()
        await editing.waitForAction()
        let second = try XCTUnwrap(editing.virtualStructure)
        XCTAssertEqual(second.name, "Second")
        XCTAssertEqual(second.origin, fixture.origin)
        XCTAssertEqual(second.value.state(.init(x: 0, y: 1, z: 0)), BlockState.air)
        XCTAssertFalse(delivered)
        await editing.finish()
    }

    func testChangedVirtualIdentityAndRetirementRejectDelayedResults() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        for retire in [false, true] {
            editing.showVirtual(fixture.value, name: "First")
            let started = expectation(description: "Calculation started")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            var delivered = false
            editing.prepareTarget("Cleanup") { value, _, _ in
                started.fulfill()
                release.wait()
                return value
            } receive: { _, _ in
                delivered = true
            }
            await fulfillment(of: [started], timeout: 5)
            editing.showVirtual(fixture.value, name: "Second")
            if retire { editing.retire() }
            release.signal()
            await editing.waitForAction()
            XCTAssertFalse(delivered)
            XCTAssertEqual(editing.virtualStructure?.name, "Second")
        }
        await editing.finish(drainRendering: false)
    }

    func testCalculationRejectsChangedSelectionOrSourceButAllowsUnrelatedEdit() async throws {
        let fixture = try EditingTargetFixture()
        defer { fixture.remove() }
        let editing = try await fixture.editor()
        let document = editing.document
        let point = fixture.origin + BlockPosition(x: 0, y: 1, z: 0)
        for scenario in 0..<3 {
            editing.select(BlockSelection(point, point))
            editing.selectionModel.shape = .box
            let started = expectation(description: "Selection captured")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            var delivered = false
            editing.prepareTarget("Cleanup") { value, _, _ in
                started.fulfill()
                release.wait()
                return value
            } receive: { _, _ in
                delivered = true
            }
            await fulfillment(of: [started], timeout: 5)
            if scenario == 0 {
                editing.selectionModel.shape = .floor
            } else {
                let changed = scenario == 1 ? point : fixture.origin + BlockPosition(x: 0, y: 16, z: 0)
                let value = scenario == 1 ? fixture.dirt : fixture.leaves
                _ = try await document.fill(BlockSelection(changed, changed), with: value, id: UUID())
            }
            release.signal()
            await editing.waitForAction()
            XCTAssertEqual(delivered, scenario == 2, editing.statusModel.message)
        }
        await editing.finish()
    }
}

@MainActor private final class EditingTargetFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let origin = BlockPosition(x: 16, y: -4, z: 0)
    let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    let leaves = BlockState(name: "minecraft:oak_leaves", properties: [:])
    let value: BlockClipboard
    let file: URL
    private var original: CapturedSelection?
    var bounds: BlockSelection { value.selection(at: origin) }

    init() throws {
        file = directory.appendingPathComponent("garden.nbt")
        let object = BlockEntity(position: .init(x: 3, y: 1, z: 0), data: .compound(["id": .string("mod:plant"), "Custom": .long(99)]))
        let passenger = NBT.compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([5, 6, 7, 8]), "Pos": .list(type: 6, [.double(4.5), .double(2), .double(0.5)]),
        ])
        let entity = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]), "Custom": .long(42),
            "Pos": .list(type: 6, [.double(4.5), .double(1), .double(0.5)]), "Passengers": .list(type: 10, [passenger]),
        ])
        value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(5, 19, 1), palette: [dirt, leaves, BlockState(name: "minecraft:wheat", properties: [:]), BlockState.air],
            indices: [0, 0, 0, 0, BlockClipboard.omitted, 1, 1, 2, 1, 0] + [UInt32](repeating: 3, count: 85), objects: [object], entities: [entity])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil) else { throw WorldError.invalid("Invalid fixture") }
        fields["StructuraOrigin"] = .ints([Int32(origin.x), Int32(origin.y), Int32(origin.z)])
        try StructureFormat.writeRoot(.compound(fields), to: file)
    }

    func editor() async throws -> EditingSession {
        let structure = try StructureSource(file: file)
        let backing = DocumentPersistence.structure(structure)
        let document = WorldDocument(
            world: file,
            bounds: structure.bounds, persistence: backing, read: { try backing.source($0) })
        return EditingSession(document: document, structure: structure) { _ in }
    }

    func configureMaterialLayer(_ editing: EditingSession) {
        editing.select(bounds)
        editing.selectedCells = Set([0, 3, 4].map { origin + BlockPosition(x: $0, y: 1, z: 0) })
        editing.groundModel.layerMinimum = origin.y + 1
        editing.groundModel.layerMaximum = origin.y + 1
        editing.groundModel.layerFilter = "oak_leaves | dirt"
        editing.groundModel.layerReplacement = "minecraft:stone"
    }

    func captureOriginal(_ document: WorldDocument) async throws {
        original = try await document.readSelection(SelectionRequest(selection: bounds))
    }

    func verifyMaterialLayer(_ document: WorldDocument) async throws {
        let captured = try await document.readSelection(SelectionRequest(selection: bounds))
        verifyMaterialLayer(captured.value, original: try XCTUnwrap(original).value)
    }

    private func verifyMaterialLayer(_ changed: BlockClipboard, original: BlockClipboard) {
        XCTAssertEqual(changed.state(.init(x: 0, y: 1, z: 0))?.name, "minecraft:stone")
        XCTAssertEqual(changed.state(.init(x: 1, y: 1, z: 0)), leaves)
        XCTAssertEqual(changed.state(.init(x: 3, y: 1, z: 0)), leaves)
        XCTAssertEqual(changed.state(.init(x: 4, y: 1, z: 0)), dirt)
        XCTAssertEqual(changed.state(.zero), dirt)
        XCTAssertEqual(changed.objects, original.objects)
        XCTAssertEqual(changed.entities, original.entities)
    }

    func verifyMaterialUndo(_ document: WorldDocument) async throws {
        let undone = try await document.readSelection(SelectionRequest(selection: bounds))
        XCTAssertEqual(undone.value.indices, try XCTUnwrap(original).value.indices)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
