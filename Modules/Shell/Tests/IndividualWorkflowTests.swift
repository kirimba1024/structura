import AppKit
import Assets
import Document
import Formats
import MapsCore
import Meshing
import Observation
import TestSupport
import Voxel
import Workshop
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class IndividualWorkflowTests: XCTestCase {
    func testSelectionIsolationUsesIndependentLocalUndoWithoutChoosingASaveLocation() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let parent = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 4, y: 0, z: 4), .init(x: 6, y: 2, z: 6))
        parent.select(selection)
        await parent.waitForSelection()
        let original = try await parent.document.readSelection(SelectionRequest(selection: selection))
        let disk = try Data(contentsOf: fixture.file)
        let revision = parent.documentRevision
        let history = await parent.document.history()
        let visibleHistory = parent.statusModel.history
        let camera = session.cameraPresentation
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing, child.details)
        XCTAssertFalse(editing === parent)
        XCTAssertFalse(editing.document === parent.document)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertTrue(editing.isNewStructure)
        let bounds = BlockSelection(.zero, .init(x: 2, y: 2, z: 2))
        let point = BlockPosition.zero
        let size = IsolateSpace.minimumSize
        XCTAssertEqual(editing.documentBounds, BlockSelection(.zero, .init(x: size.x - 1, y: size.y - 1, z: size.z - 1)))
        let placeholder = try XCTUnwrap(editing.structure).file
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        child.chooseIsolateTool(.select)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection, BlockSelection(point, point))
        editing.perform { document, id in
            try await document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
        let changedColumn = try await editing.document.column(point.column)
        XCTAssertEqual(changedColumn?.sections[0]?.state(point.x, point.y, point.z).name, "minecraft:glass")
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let copy = try await editing.document.readSelection(SelectionRequest(selection: bounds))
        XCTAssertEqual(copy.value.indices.map { copy.value.palette[Int($0)] }, original.value.indices.map { original.value.palette[Int($0)] })
        XCTAssertEqual(copy.value.objects, original.value.objects)
        XCTAssertEqual(copy.value.entities, original.value.entities)
        let unchanged = try await parent.document.readSelection(SelectionRequest(selection: selection))
        XCTAssertEqual(unchanged.value.indices.map { unchanged.value.palette[Int($0)] }, original.value.indices.map { original.value.palette[Int($0)] })
        XCTAssertEqual(unchanged.value.objects, original.value.objects)
        XCTAssertEqual(unchanged.value.entities, original.value.entities)
        XCTAssertEqual(parent.documentRevision, revision)
        let parentHistory = await parent.document.history()
        XCTAssertEqual(parentHistory, history)
        XCTAssertEqual(parent.statusModel.history, visibleHistory)
        XCTAssertFalse(parent.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
        XCTAssertFalse(FileManager.default.fileExists(atPath: placeholder.path))
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(session.cameraPresentation, camera)
        await session.shutdown()
    }

    func testTemplatePlacesDirectlyIntoWorldAndStructureWithSeparateUndo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Placement world")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let parent = try XCTUnwrap(session.editing, session.details)
        let individual = session.individual
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.editor)
        let editing = try XCTUnwrap(child.editing, child.details)
        child.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: child)
        await individual.waitUntilIdle()
        try XCTUnwrap(individual.draft).count.edit(3)
        XCTAssertTrue(individual.canPlace(in: child, target: .world))
        individual.place(in: child, target: .world)
        await individual.waitUntilIdle()
        XCTAssertFalse(session.workshop.active)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertFalse(session.application.jigsaw.shown)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(parent.isStamping)
        XCTAssertNil(parent.preview)
        XCTAssertNil(individual.draft)
        XCTAssertEqual(session.paletteTab, .items)
        XCTAssertFalse(session.canBrushScene)
        parent.setPlacementCoordinate(.x, to: 4.25)
        XCTAssertTrue(parent.moveEntityPreview(to: SIMD3(4.25, 2, 4.5)))
        parent.apply()
        await parent.waitForAction()
        let placed = try await parent.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(placed?.entities.last?.data["Item"]?["count"], .int(3))
        parent.undo()
        await parent.waitForAction()
        let parentState = await parent.document.status()
        XCTAssertFalse(parentState.isDirty)
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        try XCTUnwrap(individual.draft).count.edit(3)
        individual.place(in: session, target: .structure)
        await individual.waitUntilIdle()
        XCTAssertTrue(session.workshop.active)
        XCTAssertNil(child.toolWorkspace)
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertFalse(session.workshop.isJigsawRoom)
        XCTAssertTrue(session.workshop.isolationReturnDocument === session)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertNil(individual.draft)
        XCTAssertEqual(child.paletteTab, .items)
        XCTAssertFalse(child.canBrushScene)
        editing.setPlacementCoordinate(.x, to: 8.25)
        XCTAssertTrue(editing.moveEntityPreview(to: SIMD3(8.25, 1, 8.5)))
        editing.apply()
        await editing.waitForAction()
        let structure = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(structure?.entities.first?.data["Item"]?["count"], .int(3))
        let structureHistory = await editing.document.history()
        XCTAssertEqual(structureHistory.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let structureState = await editing.document.status()
        XCTAssertFalse(structureState.isDirty)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertFalse(session.application.jigsaw.shown)
        await session.shutdown()
    }

    func testPaintCatalogReplacesTheContentAndCancelsUnacceptedObjectData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.setApplyImmediately(false)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        editing.objectModel.objectNBT = "{id:'minecraft:chest',CustomChest:123L,Items:[]}"
        session.openPalette()
        session.choosePalette("minecraft:player", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.objectModel.dataInput.current(.block(point)))
        session.choosePalette("minecraft:sheep", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        try editing.stamp(at: BlockPosition(x: 10, y: 1, z: 3))
        await editing.previewWork.wait()
        let proposal = try XCTUnwrap(editing.preview)
        let value = try XCTUnwrap(proposal.validatedEdits().first?.clipboard)
        session.choosePalette("minecraft:stone", kind: .block)
        await session.palettePlacement.wait()
        session.choosePalette("minecraft:player", kind: .player)
        await session.palettePlacement.wait()
        XCTAssertFalse(value.entities?.isEmpty ?? true)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.paintClipboard)
        XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:stone")
        XCTAssertNil(editing.objectModel.dataInput.current(.block(point)))
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertNil(session.individual.draft)
        await session.shutdown()
    }

    func testLateTemplatePreviewMutationAndPlacementPreserveNewerEdits() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        XCTAssertTrue(draft.previewIsCurrent)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        for action in 0..<3 {
            let before = draft.value
            let issueCount = session.issues.issues.count
            if action == 0 { draft.value.text = "{not-valid" }
            let started = expectation(description: "Individual worker held \(action)")
            let holding = Task {
                try await editing.files.run {
                    started.fulfill()
                    gate.wait()
                    return true
                }
            }
            await fulfillment(of: [started], timeout: 5)
            switch action {
            case 0: individual.refresh(in: session)
            case 1:
                draft.count.edit(7)
                individual.refresh(in: session)
            default: individual.place(in: session)
            }
            XCTAssertTrue(individual.busy)
            draft.value = try before.settingCount(11 + action)
            if action == 1 { draft.count.edit(11 + action) }
            XCTAssertFalse(draft.previewIsCurrent)
            XCTAssertTrue(draft.previewStatus.contains("needs updating"))
            gate.signal()
            _ = try await holding.value
            await individual.waitUntilIdle()
            XCTAssertEqual(try SNBT.decode(draft.value.text)["Item"]?["count"], .int(Int32(11 + action)))
            if action == 1 { XCTAssertEqual(draft.count.value, 11 + action) }
            XCTAssertFalse(draft.previewIsCurrent)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(session.templateFieldsShown)
            XCTAssertEqual(session.issues.issues.count, issueCount)
            individual.refresh(in: session)
            await individual.waitUntilIdle()
            XCTAssertTrue(draft.previewIsCurrent)
        }
        individual.discardTemplate(in: session)
        let started = expectation(description: "Catalog category changed while preparing")
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        individual.choose("minecraft:sheep", kind: .entity, in: session)
        individual.catalogKind = .block
        gate.signal()
        _ = try await holding.value
        await individual.waitUntilIdle()
        XCTAssertEqual(individual.kind, .entity)
        XCTAssertEqual(individual.identifier, "minecraft:sheep")
        XCTAssertEqual(individual.catalogKind, .block)
        await session.shutdown()
    }

    func testPaintCatalogWithoutSelectionPlacesOneEntityWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        editing.setApplyImmediately(false)
        editing.clear()
        session.openPalette()
        session.choosePalette("minecraft:sheep", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertTrue(session.paintCatalogShown)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(session.individual.draft)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.placement.creatures)
        XCTAssertFalse(editing.placement.blocks)
        editing.stamp(fixture.ray(10.25))
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        session.choosePointerTool(.select)
        let placed = try await editing.document.column(.init(x: 0, z: 0))
        let sheep = try XCTUnwrap(placed?.entities.first { $0.id == "minecraft:sheep" })
        XCTAssertEqual(sheep.position, SIMD3(10.25, 1, 2.5))
        XCTAssertEqual(sheep.data["PersistenceRequired"], .byte(1))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(undone?.entities.count, 2)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testLiveEntityNBTStillAppliesAndUndoesThroughSelectData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.value.entities![0]])).first)
        editing.select(entity)
        session.openDataEditor()
        await editing.waitForDataChange()
        XCTAssertEqual(session.activeDataContext?.target, .entities)
        let root = try SNBT.decode(editing.objectModel.entitiesNBT)
        editing.objectModel.entitiesNBT = try SNBT.encode(
            NBTPath(components: [.key("Entities"), .index(0), .key("CustomCow")]).replacing(in: root, with: .long(73)))
        editing.proposeEntities()
        await editing.waitForDataChange()
        editing.apply()
        await editing.waitForAction()
        let after = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(after?.entities.first?.data["CustomCow"], .long(73))
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(undone?.entities.first?.data["CustomCow"], .long(42))
        await session.shutdown()
    }

    func testChangingWorkspaceClosesTheTemplateAndPlacementUsesFreshInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        let parent = try XCTUnwrap(session.editing)
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        try XCTUnwrap(individual.draft).count.edit(7)
        individual.refresh(in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        try await session.workshop.create(fixture.value, to: fixture.root.appendingPathComponent("child.nbt"), origin: session)
        let child = try XCTUnwrap(session.workshop.editor)
        await child.waitForOpening()
        XCTAssertTrue(child.individual === individual)
        child.openTemplateFields()
        await individual.waitUntilIdle()
        XCTAssertNil(individual.draft)
        individual.choose("minecraft:diamond", kind: .item, in: child)
        await individual.waitUntilIdle()
        XCTAssertFalse(individual.draft === draft)
        try XCTUnwrap(individual.draft).count.edit(7)
        let editing = try XCTUnwrap(child.editing)
        individual.place(in: child)
        await individual.waitUntilIdle()
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertNil(parent.preview)
        XCTAssertEqual(editing.paintClipboard?.entities?.first?["Item"]?["count"], .int(7))
        editing.cancel()
        session.workshop.returnToDocument()
        WorkspaceCommand.structure.perform(in: session)
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertNil(individual.draft)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(child.toolWorkspace)
        await session.shutdown()
    }

    func testWorldIndividualEntersANewStructureWithoutAFileDialogAndReturnsWithACopy() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let sourceRegion = world.appendingPathComponent("region/r.0.0.mca")
        let originalRegion = try Data(contentsOf: sourceRegion)
        var dialogs = 0
        let session = try await openWorldWithInventoryCopy(
            at: world,
            dialogs: WindowDialogs { _, complete in
                dialogs += 1
                complete(.cancel)
            })
        let parent = try XCTUnwrap(session.editing)
        let originalRevision = parent.documentRevision
        let clipboard = ClipboardSnapshot(
            value: BlockClipboard(dataVersion: 3955, size: .init(x: 1, y: 1, z: 1), palette: [.air], indices: [0], objects: []), anchor: .zero)
        session.application.clipboard = clipboard
        session.setApplyImmediately(false)
        let individual = session.individual
        XCTAssertTrue(individual.canPlace(in: session, target: .newIsolate))
        individual.place(in: session, target: .newIsolate)
        await individual.waitUntilIdle()

        XCTAssertEqual(dialogs, 0)
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        XCTAssertFalse(session.templateFieldsShown)
        XCTAssertNil(individual.draft)
        XCTAssertTrue(editing.isNewStructure)
        let file = try XCTUnwrap(editing.structure?.file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(child.selectedPointerTool, .paint)
        XCTAssertEqual(child.paletteTab, .items)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(session.application.clipboard?.id, clipboard.id)

        let preparedItem = try XCTUnwrap(editing.paintClipboard?.entities?.first?["Item"], "Paint must receive the validated dropped item")
        XCTAssertEqual(preparedItem["count"], .int(3))
        let point = BlockPosition(x: 3, y: 1, z: 3)
        try editing.stamp(at: point)
        await editing.previewWork.wait()
        let beforeApply = try await editing.document.column(point.column)
        XCTAssertTrue(try XCTUnwrap(beforeApply, "The placement column must exist").entities.isEmpty)
        guard editing.canApplyPreview else {
            XCTFail(editing.previewFailure ?? editing.previewDetail)
            await session.shutdown()
            return
        }
        let beforeRevision = await editing.document.revision
        editing.apply()
        await editing.waitForAction()
        let afterRevision = await editing.document.revision
        XCTAssertEqual(afterRevision, beforeRevision + 1, editing.statusModel.message)
        let placed = try await editing.document.column(point.column)
        let dropped = try XCTUnwrap(placed?.entities.first { $0.id == "minecraft:item" }, editing.statusModel.message)
        let item = try XCTUnwrap(dropped.data["Item"], "The dropped item must still have its Item compound")
        XCTAssertEqual(item, preparedItem)
        let custom = item["components"]?["minecraft:custom_data"]
        XCTAssertEqual(item["id"], .string("minecraft:diamond"))
        XCTAssertEqual(item["count"], .int(3))
        XCTAssertEqual(custom?["AuditTag"], .long(43))
        XCTAssertEqual(custom?["RawTag"], .long(99))
        XCTAssertEqual(custom?["TypedEmpty"], .list(type: 12, []))
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(point.column)
        XCTAssertTrue(undone?.entities.isEmpty ?? true)
        XCTAssertEqual(parent.documentRevision, originalRevision)
        XCTAssertEqual(session.application.clipboard?.id, clipboard.id)
        let parentState = await parent.document.status()
        XCTAssertFalse(parentState.isDirty)
        XCTAssertFalse(parentState.canUndo)
        XCTAssertEqual(try Data(contentsOf: sourceRegion), originalRegion)
        session.workshop.returnToDocument()
        XCTAssertFalse(session.templateFieldsShown)
        XCTAssertNil(individual.draft)
        WorkspaceCommand.structure.perform(in: session)
        XCTAssertTrue(session.workshop.activeEditor === child)
        await session.shutdown()
    }

    func testNewIsolatePlacementKeepsTheOpenCopyOnCancelAndValidationFailure() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = try await openWorldWithInventoryCopy(at: world)
        let individual = session.individual
        let form = try XCTUnwrap(individual.draft)
        let snapshot = form.snapshot
        let field = try XCTUnwrap(form.tree.field)
        func assertCopyKept() {
            XCTAssertTrue(session.templateFieldsShown)
            XCTAssertTrue(individual.draft === form)
            XCTAssertTrue(form.matches(snapshot))
            XCTAssertEqual(form.tree.field, field)
            XCTAssertNil(form.failure)
            XCTAssertNil(session.isolatedDocument)
            XCTAssertNil(session.workshop.opening)
            XCTAssertFalse(session.workshop.preparingEditor)
        }

        individual.place(in: session, target: .newIsolate)
        XCTAssertTrue(individual.placingInNewIsolate)
        XCTAssertFalse(session.workshop.preparingEditor)
        XCTAssertTrue(EditorCommand.cancel.enabled(in: session))
        EditorCommand.cancel.perform(in: session)
        await individual.waitUntilIdle()
        assertCopyKept()

        let opening = expectation(description: "Cancel while the private room is being created")
        withObservationTracking {
            _ = session.workshop.opening
        } onChange: {
            MainActor.assumeIsolated {
                XCTAssertTrue(EditorCommand.cancel.enabled(in: session))
                EditorCommand.cancel.perform(in: session)
                opening.fulfill()
            }
        }
        individual.place(in: session, target: .newIsolate)
        await individual.waitUntilIdle()
        await fulfillment(of: [opening], timeout: 5)
        assertCopyKept()

        form.count.edit("invalid")
        individual.place(in: session, target: .newIsolate)
        await individual.waitUntilIdle()
        XCTAssertTrue(form.failure?.contains("Item count") == true)
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertTrue(individual.draft === form)
        XCTAssertEqual(form.value.text, snapshot.value.text)
        XCTAssertEqual(form.count.text, "invalid")
        XCTAssertEqual(form.tree.field, field)
        XCTAssertNil(session.isolatedDocument)

        form.count.edit(3)
        individual.place(in: session, target: .newIsolate)
        await individual.waitUntilIdle()
        XCTAssertTrue(session.isolatedDocument?.editing?.isStamping == true)
        XCTAssertNil(individual.draft)
        await session.shutdown()
    }

    private func openWorldWithInventoryCopy(at world: URL, dialogs: WindowDialogs = WindowDialogs()) async throws -> DocumentSession {
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Individual world")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]), dialogs: dialogs)
        let materials = try TestResources.materials()
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        let root: NBT = .compound([
            "Inventory": .list(
                type: 10,
                [
                    .compound([
                        "Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(1),
                        "components": .compound([
                            "minecraft:custom_data": .compound(["AuditTag": .long(42), "RawTag": .long(98), "TypedEmpty": .list(type: 12, [])])
                        ]),
                    ])
                ])
        ])
        let copy = try InventoryItemCopy.read(SNBT.encode(root), slot: 0, key: "Inventory", path: [], dataVersion: 3955, baseline: root)
        let individual = session.individual
        XCTAssertTrue(individual.editItemCopy(copy, source: "Inventory", in: session))
        await individual.waitUntilIdle()
        let form = try XCTUnwrap(individual.draft)
        XCTAssertTrue(form.previewIsCurrent)
        form.count.edit(3)
        let customData: [NBTPath.Component] = [.key("Item"), .key("components"), .key("minecraft:custom_data")]
        let token = NBTPath(components: customData + [.key("RawTag")])
        form.value.text = try SNBT.encode(token.replacing(in: SNBT.decode(form.value.text), with: .long(99)))
        form.tree.choose(NBTOutline.row(.long(42), path: customData + [.key("AuditTag")]), value: .long(42), source: form.value.text)
        form.tree.field?.draft = "43L"
        XCTAssertTrue(form.hasPendingFields)
        return session
    }

    func testLateTemplateCannotReplaceAnotherWorkspaceOrReopenedDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:cow", kind: .entity, in: session)
        let request = Task { await individual.waitUntilIdle() }
        session.openMap(.north)
        await request.value
        XCTAssertNil(individual.draft)
        XCTAssertTrue(session.maps.shown)
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        individual.place(in: session)
        session.openMap(.north)
        await individual.waitUntilIdle()
        XCTAssertNil(session.editing?.preview)
        XCTAssertTrue(session.maps.shown)
        session.openTemplateFields()
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        individual.choose("minecraft:sheep", kind: .entity, in: session)
        session.open(fixture.file, preparedMaterials: materials)
        session.cancelOpening()
        await session.waitForOpening()
        await individual.waitUntilIdle()
        XCTAssertNil(individual.draft)
        individual.choose("minecraft:sheep", kind: .entity, in: session)
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        await individual.waitUntilIdle()
        XCTAssertNil(individual.draft)
        XCTAssertNil(session.toolWorkspace)
        await session.shutdown()
    }

    func testPaintCatalogAndEmptyIsolateUseTheWorldItemFormat() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        for version in [3700, 3955] {
            let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(Int32(version)), "LevelName": .string("Items")])])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: scenario.world.appendingPathComponent("level.dat"))
            let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
            let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
            session.open(scenario.world, preparedMaterials: materials)
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing, session.details)
            editing.clear()
            session.openPalette()
            session.choosePalette("minecraft:diamond", kind: .item)
            await session.palettePlacement.wait()
            let value = try XCTUnwrap(editing.placement.stamp?.clipboard)
            XCTAssertEqual(value.dataVersion, version)
            if version == 3700 {
                XCTAssertEqual(value.entities?.first?["Item"]?["Count"], .byte(1))
            } else {
                XCTAssertEqual(value.entities?.first?["Item"]?["count"], .int(1))
            }
            session.showIsolate()
            await session.workshop.waitUntilReady()
            XCTAssertEqual(session.workshop.activeEditor?.editing?.structure?.clipboard.dataVersion, version)
            XCTAssertTrue(editing.isStamping)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await session.shutdown()
        }
    }

    func testSavedPlayerUsesSelectDataAndItsOwnSaveWithoutBecomingAPlaceableEntity() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        await session.players.choose(scenario.player.id)
        session.openPlayerDataEditor(tab: .inventory)
        let context = try XCTUnwrap(session.activeDataContext)
        XCTAssertEqual(context.target, .player)
        XCTAssertEqual(context.playerID, scenario.player.id)
        session.players.text = try SNBT.encode(scenario.updated)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertTrue(session.players.hasUnacceptedInput(for: scenario.player.id))
        let input = session.players.text
        session.refreshPlayerDataPreview(context)
        await session.playerData.wait()
        await editing.projections.waitUntilIdle()
        XCTAssertTrue(editing.projections.isEntity)
        XCTAssertEqual(session.players.text, input)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertTrue(session.players.hasUnacceptedInput(for: scenario.player.id))
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        session.closeDataEditor()
        session.openPlayerDataEditor(tab: .inventory)
        XCTAssertEqual(try SNBT.decode(session.players.text), scenario.player.player)
        XCTAssertFalse(session.players.hasUnacceptedInput(for: scenario.player.id))
        session.players.text = input
        EditorCommand.apply.perform(in: session)
        await session.dataWork.waitForAcceptance()
        XCTAssertTrue(session.players.hasUnsavedChanges, session.players.status)
        XCTAssertFalse(session.players.hasUnacceptedInput(for: scenario.player.id))
        session.closeDataEditor()
        session.openPlayerDataEditor(tab: .inventory)
        XCTAssertEqual(try SNBT.decode(session.players.text), scenario.updated)
        XCTAssertNil(session.individual.draft)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.savePlayerData()
        XCTAssertFalse(session.players.hasUnsavedChanges, session.players.status)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, scenario.updated)
        let data = DataWorkspace(session: session, editing: editing, players: session.players, context: try XCTUnwrap(session.activeDataContext))
        let original = session.players.text
        await session.players.choose(nil)
        XCTAssertEqual(data.text.wrappedValue, original)
        data.text.wrappedValue = "{WrongProfile:1b}"
        XCTAssertEqual(session.players.documentText(for: scenario.player.id), original)
        await session.shutdown()
    }

    func testInspectAndIsolateShortcutsUseTheCanonicalWorkspacesAndRespectTextFocus() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let viewport = MetalViewport(session: session)
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        func key(_ code: UInt16, repeatEvent: Bool = false) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: repeatEvent, keyCode: code))
        }
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual), editingText: true))
        XCTAssertFalse(viewport.handleWorkspaceKey(with: try key(ViewportKey.structure), editingText: true))
        XCTAssertNil(session.activeDataContext)
        XCTAssertNil(session.toolWorkspace)
        let selection = editing.selection
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual)))
        let context = try XCTUnwrap(session.currentSelectionActions)
        XCTAssertNil(session.activeDataContext)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.individual, repeatEvent: true)))
        XCTAssertEqual(session.currentSelectionActions?.target, context.target)
        XCTAssertTrue(viewport.handleWorkspaceKey(with: try key(ViewportKey.structure)))
        await session.workshop.waitUntilReady()
        XCTAssertTrue(session.workshop.activeEditor?.isIsolatedWorkspace == true)
        XCTAssertEqual(editing.selection, selection)
        await session.shutdown()
    }

    func testItemComponentsCountTypePassengersAndCopyIdentityArePreserved() throws {
        let components: NBT = .compound(["minecraft:custom_data": .compound(["Number": .long(101), "Empty": .list(type: 8, [])])])
        for version in [3700, 3955] {
            var template = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: version)
            guard case .compound(var root) = try SNBT.decode(template.text), case .compound(var stack)? = root["Item"] else { return XCTFail("Item template") }
            stack["components"] = components
            root["Item"] = .compound(stack)
            template = try IndividualTemplate.copy(
                BlockClipboard(
                    dataVersion: version, size: SIMD3(1, 1, 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: [.compound(root)]),
                kind: .item)
            template = try template.settingCount(7)
            let clipboard = try template.clipboard()
            let stored = try XCTUnwrap(clipboard.entities?.first?["Item"])
            XCTAssertEqual(stored[version >= 3837 ? "count" : "Count"], version >= 3837 ? .int(7) : .byte(7))
            XCTAssertEqual(stored["components"], components)
            let entities = try EntityTree.translated(clipboard.entities ?? [], by: SIMD3(4.25, 2, 6.5), copy: true)
            XCTAssertNotEqual(entities.first?["UUID"], clipboard.entities?.first?["UUID"])
            XCTAssertEqual(entities.first?["Item"], stored)
        }
        XCTAssertThrowsError(try IndividualTemplate.create(kind: .player, identifier: "minecraft:player", dataVersion: 3955))
        let player = IndividualTemplate(kind: .entity, state: .air, text: "{id:\"minecraft:player\",Pos:[0d,0d,0d]}", dataVersion: 3955)
        XCTAssertThrowsError(try player.clipboard())
    }

    func testPreviewBlockStatePreservesTypedBlockDataAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.selectionModel.information.wait()
        let old = try XCTUnwrap(editing.selectionModel.selectionState)
        let new = try BlockCatalog.resolve("minecraft:chest[facing=east]")
        editing.previewIndividualState(new, expected: old, at: point)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let changed = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(changed.state(.zero), new)
        XCTAssertEqual(changed.objects.first?.data["CustomChest"], .long(99))
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(undone.state(.zero), old)
        XCTAssertEqual(undone.objects.first?.data["CustomChest"], .long(99))
        await fixture.session.shutdown()
    }
}
