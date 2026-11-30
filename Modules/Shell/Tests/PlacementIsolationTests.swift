import Assets
import Concurrency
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

@MainActor final class PlacementIsolationTests: XCTestCase {
    func testProtectedSpaceCopyExportsASeparateVariantWithoutEditingItsSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(fixture.value.selection(at: .zero))
        let history = await editing.document.history()
        for space in PlacementSpace.allCases {
            editing.prepareProtectedSpace(space)
            await editing.waitForAction()
            let copied = try XCTUnwrap(editing.clipboard, editing.statusModel.message)
            XCTAssertEqual(copied.objects.first?.data["CustomChest"], .long(99))
            XCTAssertEqual(copied.entities?.count, 2)
            XCTAssertTrue(copied.entities?.allSatisfy { $0["CustomCow"] == .long(42) } == true)
            XCTAssertGreaterThanOrEqual(copied.size.x, fixture.value.size.x)
            let origin = try XCTUnwrap(editing.clipboardOrigin)
            XCTAssertEqual(copied.objects.first!.position + origin, fixture.value.objects.first!.position)
            let destination = fixture.root.appendingPathComponent(space.rawValue + ".nbt")
            editing.exportStructure(to: destination)
            await editing.settleCurrentAction()
            let reopened = try StructureSource(file: destination)
            XCTAssertEqual(reopened.clipboard.size, copied.size)
            XCTAssertEqual(reopened.clipboard.objects, copied.objects)
            XCTAssertEqual(reopened.clipboard.entities, copied.entities)
            let after = await editing.document.history()
            XCTAssertEqual(after, history)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        }
        await fixture.session.shutdown()
    }

    func testCatalogIntentChoosesItsCategoryBeforePreparationAndNeverEnablesAnUnrelatedBrush() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for (identifier, kind, tab) in [
            ("minecraft:diamond", IndividualKind.item, ScenePaletteTab.items),
            ("minecraft:lightning_bolt", .entity, .effects), ("minecraft:pig", .entity, .entities), ("minecraft:gold_block", .block, .blocks),
        ] {
            session.choosePalette(identifier, kind: kind)
            XCTAssertEqual(session.paletteTab, tab)
            XCTAssertEqual(session.editorMode, .paint)
            XCTAssertFalse(session.canBrushScene)
            await session.palettePlacement.wait()
            XCTAssertEqual(session.paletteTab, tab)
            XCTAssertEqual(session.canBrushScene, kind == .block)
            if kind != .block {
                XCTAssertTrue(editing.isStamping)
                session.hover(fixture.ray(1.5))
                await session.inspection.waitUntilIdle()
                XCTAssertNil(session.hoverBlock)
                XCTAssertFalse(session.cancelGhost())
                XCTAssertFalse(session.canBrushScene)
                XCTAssertNil(session.palettePrompt)
                XCTAssertTrue(editing.isStamping)
            }
        }
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testPasteApplyAndUndoKeepTheCopiedObjectCategoryWithoutFallingBackToBlockPainting() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for (index, choice) in [
            ("minecraft:diamond", IndividualKind.item, ScenePaletteTab.items),
            ("minecraft:lightning_bolt", .entity, .effects), ("minecraft:pig", .entity, .entities),
        ].enumerated() {
            let value = try IndividualTemplate.create(kind: choice.1, identifier: choice.0, dataVersion: 3955).clipboard()
            session.choosePaletteTab(.blocks)
            editing.retainClipboard(value)
            session.pasteClipboard()
            editing.setPlacementCoordinate(.x, to: 0)
            XCTAssertEqual(session.paletteTab, choice.2)
            XCTAssertEqual(session.editorMode, .paint)
            XCTAssertFalse(session.canBrushScene)
            XCTAssertFalse(editing.placement.followsCursor)
            let position = SIMD3(10.5 + Double(index) * 2, 1, 2.5)
            XCTAssertTrue(editing.moveEntityPreview(to: position))
            editing.apply()
            await editing.waitForAction()
            XCTAssertNil(editing.preview)
            let column = try await editing.document.column(.init(x: 0, z: 0))
            let entity = try XCTUnwrap(column?.entities.first { $0.position == position })
            XCTAssertEqual(entity.id, choice.1 == .item ? "minecraft:item" : choice.0)
            XCTAssertEqual(session.paletteTab, choice.2)
            XCTAssertFalse(session.canBrushScene)
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(.init(x: 0, z: 0))
            XCTAssertFalse(undone?.entities.contains { $0.position == position } ?? true)
            XCTAssertEqual(session.paletteTab, choice.2)
            XCTAssertFalse(session.canBrushScene)
        }
        editing.retainClipboard(fixture.value)
        session.pasteClipboard()
        XCTAssertEqual(session.paletteTab, .blocks)
        XCTAssertFalse(session.canBrushScene)
        XCTAssertTrue(editing.isStamping)
        session.hover(fixture.ray(1.5))
        await session.inspection.waitUntilIdle()
        XCTAssertNil(session.hoverBlock)
        XCTAssertFalse(session.cancelGhost())
        session.choosePalette("minecraft:stone", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertTrue(session.canBrushScene)
        await session.shutdown()
    }

    func testLateImportCannotInstallAGhostAfterLeavingAndReturningToPaint() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let file = fixture.root.appendingPathComponent("item.nbt")
        let value = try IndividualTemplate.create(kind: .item, identifier: "minecraft:diamond", dataVersion: 3955).clipboard()
        try StructureFormat.write(value, to: file)
        session.pasteStructure(from: file)
        await editing.settleCurrentAction()
        XCTAssertEqual(session.paletteTab, .items)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.isStamping)
        XCTAssertFalse(session.canBrushScene)
        session.choosePaletteTab(.blocks)
        let prior = editing.virtualStructure?.id
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Import worker held")
        let holding = Task {
            try await editing.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        session.pasteStructure(from: fixture.file)
        XCTAssertFalse(session.canBrushScene)
        session.openMap(.north)
        session.toggleMap()
        XCTAssertEqual(session.editorMode, .paint)
        gate.signal()
        _ = try await holding.value
        await editing.settleCurrentAction()
        XCTAssertEqual(editing.virtualStructure?.id, prior)
        XCTAssertEqual(editing.clipboard?.entities?.first?["Item"]?["id"], .string("minecraft:diamond"))
        XCTAssertNil(editing.preview)
        XCTAssertEqual(session.paletteTab, .blocks)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testLateIndividualPlacementCannotReplaceTheDestinationsNewerModeEvenAfterReturning() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Placement context")])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let parent = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.editor)
        let copy = try XCTUnwrap(child.editing)
        session.workshop.returnToDocument()
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Individual placement worker held")
        let holding = Task {
            try await parent.files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        XCTAssertTrue(individual.canPlace(in: session, target: .structure))
        individual.place(in: session, target: .structure)
        child.choosePaletteTab(.effects)
        child.choosePaletteTab(.blocks)
        gate.signal()
        _ = try await holding.value
        await individual.waitUntilIdle()
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertFalse(session.workshop.active)
        XCTAssertNil(copy.preview)
        XCTAssertNil(parent.preview)
        XCTAssertEqual(child.paletteTab, .blocks)
        let parentHistory = await parent.document.history()
        let childHistory = await copy.document.history()
        XCTAssertTrue(parentHistory.entries.isEmpty)
        XCTAssertTrue(childHistory.entries.isEmpty)
        await session.shutdown()
    }

    func testLateStructurePlacementCannotExitANewerSourceModeOrDiscardTheWorldsPreview() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let parent = try XCTUnwrap(session.editing)
        try StructureFormat.write(fixture.value, to: fixture.root.appendingPathComponent("copy.nbt"))
        try await session.workshop.openForEditing(fixture.root.appendingPathComponent("copy.nbt"))
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        for sourceChanges in [true, false] {
            let worker = await copy.document.compute
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            let started = expectation(description: "Structure capture worker held")
            let holding = Task {
                try await worker.run {
                    started.fulfill()
                    gate.wait()
                    return true
                }
            }
            await fulfillment(of: [started], timeout: 5)
            let placing = Task { try await session.workshop.placeInDocument() }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !session.workshop.busy, ContinuousClock.now < deadline { await Task.yield() }
            XCTAssertTrue(session.workshop.busy)
            let changing = sourceChanges ? child : session
            changing.choosePointerTool(.erase)
            changing.choosePointerTool(.select)
            gate.signal()
            _ = try await holding.value
            do {
                try await placing.value
                XCTFail("A changed workspace must reject the late transfer")
            } catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertTrue(session.workshop.activeEditor === child)
            XCTAssertEqual(child.editorMode, .select)
            XCTAssertTrue(child.isIsolatedWorkspace)
            XCTAssertNil(parent.preview)
        }
        parent.retainClipboard(fixture.value)
        session.pasteClipboard()
        parent.setPlacementCoordinate(.x, to: 0)
        let preview = parent.preview?.placement?.origin
        do {
            try await session.workshop.placeInDocument()
            XCTFail("A destination preview must remain available")
        } catch { XCTAssertTrue(error.localizedDescription.contains("destination preview")) }
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertEqual(parent.preview?.placement?.origin, preview)
        await session.shutdown()
    }
}
