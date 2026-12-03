import Document
import Editing
import Formats
import Foundation
import Meshing
import Voxel
import Workshop
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class UnifiedOperationsWorkflowTests: XCTestCase {
    func testSavedAnchorCanArmPasteBeforeAnAlignedDestinationIsPicked() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let anchor = BlockPosition(x: 1, y: 0, z: 1)
        let stone = try XCTUnwrap(fixture.value.state(.zero))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(128, 1, 128), palette: [stone], indices: Array(repeating: 0, count: 128 * 128), objects: [])
        let record = FragmentRecord(name: "Wide bridge", tags: [], anchor: anchor, clipboard: value)
        let file = try FragmentLibrary.save(record, to: fixture.root.appendingPathComponent("saved"))
        let item = FragmentItem(file: file, name: record.name, legacy: false)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.pasteStructure(from: file, saved: item)
        await session.workshop.waitUntilReady()
        XCTAssertTrue(editing.isStamping, editing.statusModel.fileMessage)
        let stamp = try XCTUnwrap(editing.placement.stamp)
        XCTAssertEqual(stamp.anchor, anchor)
        XCTAssertNoThrow(try stamp.edit(at: BlockPosition.zero, blocks: true, creatures: true))
        XCTAssertThrowsError(try stamp.edit(at: BlockPosition.zero - anchor, blocks: true, creatures: true))
        await session.shutdown()
    }

    func testFileAndCardPasteShareDefaultsAndKeepExplicitSavedAnchorsAndTypedData() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let folder = fixture.root.appendingPathComponent("structures")
        let saved = fixture.root.appendingPathComponent("saved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let point = BlockPosition(x: 1, y: 0, z: 0)
        var indices = [UInt32](repeating: .max, count: 8)
        indices[1] = 0
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 1, 2), palette: [try BlockCatalog.resolve("chest")], indices: indices,
            objects: [
                BlockEntity(
                    position: point,
                    data: .compound([
                        "id": .string("minecraft:chest"), "x": .int(1), "y": .int(0), "z": .int(0),
                        "Items": .list(type: 10, []), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
                    ]))
            ])
        let file = folder.appendingPathComponent("Pattern.nbt")
        try StructureFormat.write(value, to: file)
        let record = FragmentRecord(name: "Saved pattern", tags: ["Exact"], anchor: .init(x: 3, y: 0, z: 1), clipboard: value)
        let recordFile = try FragmentLibrary.save(record, to: saved)
        let bytes = try Data(contentsOf: file)
        let recordBytes = try Data(contentsOf: recordFile)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.setApplyImmediately(true)
        let collection = session.workshop.collection
        collection.configureSavedCopies(directory: saved, legacy: fixture.root.appendingPathComponent("legacy"))
        collection.load(folder)
        await collection.waitUntilIdle()
        for route in 0...2 {
            editing.pasteOptions = PasteOptions(includeAir: false, copies: 3, step: SIMD3(2, 0, 0), filter: "stone[")
            if route == 0 {
                session.pasteStructure(from: file)
            } else {
                session.workshop.browseCollection()
                await collection.waitUntilIdle()
                let entry = try XCTUnwrap(collection.matches.first { ($0.savedCopy != nil) == (route == 2) })
                session.workshop.pasteCollectionEntry(entry, revision: collection.revision)
            }
            await session.workshop.waitUntilReady()
            let anchor = route == 2 ? record.anchor : BlockPosition(x: 2, y: 0, z: 1)
            XCTAssertEqual(editing.clipboardAnchor, anchor)
            XCTAssertEqual(editing.placement.stamp?.anchor, anchor)
            XCTAssertEqual(editing.pasteOptions, PasteOptions())
            XCTAssertEqual(editing.virtualStructure?.value.indices, value.indices)
            XCTAssertTrue(editing.isStamping, editing.statusModel.fileMessage)
            XCTAssertFalse(session.workshop.collectionShown)
            let destination = BlockPosition(x: 10 + route * 8, y: 1, z: 3)
            editing.stamp(BlockRay(origin: SIMD3(Double(destination.x) + 0.5, 5, 3.5), direction: SIMD3(0, -1, 0)))
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            let block = destination - anchor + point
            let pasted = try await editing.document.readSelection(BlockSelection(block, block))
            XCTAssertEqual(pasted.state(.zero)?.name, "minecraft:chest")
            XCTAssertEqual(pasted.objects.first?.data["Foreign"], .long(9_007_199_254_740_993))
            XCTAssertEqual(pasted.objects.first?.data["Empty"], .list(type: 4, []))
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try Data(contentsOf: recordFile), recordBytes)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 3)
        await session.shutdown()
    }

    func testConnectedAndSurfaceModesKeepTheirOwnSettingsAndDoNotChangeTheDocument() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 5, 8), floorHeight: 0)
        defer { fixture.remove() }
        let connected: Set<BlockPosition> = [.init(x: 1, y: 1, z: 1), .init(x: 2, y: 1, z: 1), .init(x: 1, y: 2, z: 1)]
        var indices = fixture.value.indices
        for point in connected.union([.init(x: 3, y: 3, z: 3)]) { indices[point.x + point.z * 8 + point.y * 64] = 1 }
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: fixture.value.dataVersion, size: fixture.value.size, palette: fixture.value.palette, indices: indices,
                objects: fixture.value.objects, entities: fixture.value.entities), to: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let before = await editing.document.snapshot()
        let area = BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 3, y: 3, z: 3))
        let source = try await editing.document.readSelection(area)
        XCTAssertEqual(source.state(.zero)?.name, "minecraft:stone")
        editing.transformAxis = .x
        for planar in [false, true] {
            editing.select(area)
            await editing.waitForSelection()
            await editing.waitForDataChange()
            editing.selectionModel.connectedPlanar = planar
            editing.selectionModel.connectedPlaneAxis = .y
            editing.selectConnected()
            await editing.waitForDataChange()
            XCTAssertEqual(editing.selectedCells, planar ? connected.filter { $0.y == 1 } : connected, editing.statusModel.message)
            XCTAssertEqual(editing.transformAxis, .x)
        }
        for above in [false, true] {
            editing.select(area)
            await editing.waitForSelection()
            await editing.waitForDataChange()
            let selected = editing.selectedCells
            editing.selectionModel.surfaceAbove = above
            XCTAssertEqual(editing.selectedCells, selected)
            editing.selectSurface()
            await editing.waitForDataChange()
            let expected: Set<BlockPosition> =
                above
                ? [.init(x: 1, y: 3, z: 1), .init(x: 2, y: 2, z: 1)]
                : [.init(x: 1, y: 2, z: 1), .init(x: 2, y: 1, z: 1), .init(x: 3, y: 3, z: 3)]
            XCTAssertEqual(editing.selectedCells, expected, editing.statusModel.message)
            XCTAssertEqual(editing.transformAxis, .x)
        }
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testPropertiesBatchUsesTheSelectionMaskAndKeepsTypesThroughApplySaveAndUndo() async throws {
        for target in [DataEditorContext.Target.block, .entities] {
            for immediate in [false, true] {
                for masked in [false, true] {
                    let fixture = try batchFixture()
                    defer { fixture.remove() }
                    await fixture.open()
                    let session = fixture.session
                    let editing = try XCTUnwrap(session.editing)
                    let area = BlockSelection(.zero, .init(x: 9, y: 3, z: 7))
                    let before = try await editing.document.readSelection(area)
                    editing.select(area)
                    if masked { editing.selectedCells = [.init(x: 5, y: 1, z: 5), .init(x: 2, y: 1, z: 2)] }
                    session.setApplyImmediately(immediate)
                    session.openDataEditor(tab: .fields)
                    await editing.waitForDataChange()
                    let initial = try XCTUnwrap(session.dataEditor)
                    XCTAssertEqual(initial.target, .block)
                    XCTAssertTrue(initial.bulkBlocks)
                    XCTAssertNil(initial.draft(in: editing))
                    if target == .entities {
                        session.changeDataScope(.entities, from: initial)
                        await editing.waitForDataChange()
                    }
                    let context = try XCTUnwrap(session.dataEditor)
                    editing.objectModel.nbtPath = "Shared"
                    editing.objectModel.nbtValue = "7L"
                    session.previewSelectedNBTChanges(context)
                    await editing.waitForAction()
                    await editing.previewWork.wait()
                    if !immediate {
                        let pending = try await editing.document.readSelection(area)
                        XCTAssertEqual(pending.objects, before.objects)
                        XCTAssertTrue(EditorCommand.apply.enabled(in: session), editing.statusModel.message)
                        EditorCommand.apply.perform(in: session)
                        await editing.waitForAction()
                    }
                    let result = try await editing.document.readSelection(area)
                    XCTAssertEqual(result.objects.first?.data["Shared"], .long(target == .block ? 7 : 9_007_199_254_740_993))
                    if target == .entities { XCTAssertEqual(result.objects, before.objects) } else { XCTAssertEqual(result.entities, before.entities) }
                    XCTAssertEqual(result.objects.first?.data["CustomChest"], .long(99))
                    let entities = try WorldEntity.read(result.entities.map { .list(type: 10, $0) }, dataVersion: result.dataVersion).sorted {
                        $0.position.x < $1.position.x
                    }
                    XCTAssertEqual(entities.count, 2)
                    XCTAssertEqual(entities.first?.data["Shared"], .long(target == .entities ? 7 : 9_007_199_254_740_993))
                    XCTAssertEqual(entities.last?.data["Shared"], .long(masked || target == .block ? 9_007_199_254_740_993 : 7))
                    XCTAssertTrue(entities.allSatisfy { $0.data["CustomCow"] == .long(42) && $0.data["Empty"] == .list(type: 4, []) })
                    let history = await editing.document.history()
                    XCTAssertEqual(history.entries.count, 1)
                    _ = try await editing.document.save()
                    editing.undo()
                    await editing.waitForAction()
                    let restored = try await editing.document.readSelection(area)
                    XCTAssertEqual(restored.objects, before.objects)
                    XCTAssertEqual(restored.entities, before.entities)
                    editing.redo()
                    await editing.waitForAction()
                    let redone = try await editing.document.readSelection(area)
                    XCTAssertEqual(redone.objects, result.objects)
                    XCTAssertEqual(redone.entities, result.entities)
                    await session.shutdown()
                }
            }
        }
    }

    func testPropertiesBatchRejectsLateResultsAfterNavigationNewInputOrAnotherSelection() async throws {
        for change in ["close", "input", "selection"] {
            let fixture = try batchFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            editing.select(BlockSelection(.zero, .init(x: 9, y: 3, z: 7)))
            session.setApplyImmediately(true)
            session.openDataEditor(tab: .fields)
            await editing.settleCurrentAction()
            let context = try XCTUnwrap(session.dataEditor)
            let before = await editing.document.snapshot()
            editing.objectModel.nbtPath = "Shared"
            editing.objectModel.nbtValue = "7L"
            let began = expectation(description: "Batch worker held")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    began.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [began], timeout: 5)
            session.previewSelectedNBTChanges(context)
            if change == "close" { session.closeDataEditor() }
            if change == "input" { editing.objectModel.nbtValue = "9L" }
            if change == "selection" { editing.select(BlockSelection(.zero, .zero)) }
            release.signal()
            try await holding.value
            await editing.settleCurrentAction()
            let after = await editing.document.snapshot()
            XCTAssertEqual(after.stateDigest, before.stateDigest)
            XCTAssertNil(editing.preview)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            await session.shutdown()
        }
    }

    private func batchFixture() throws -> EditorFeedbackFixture {
        let fixture = try EditorFeedbackFixture()
        func fields(_ value: NBT) -> NBT {
            guard case .compound(var fields) = value else { return value }
            fields["Shared"] = .long(9_007_199_254_740_993)
            fields["Empty"] = .list(type: 4, [])
            return .compound(fields)
        }
        let objects = fixture.value.objects.map { BlockEntity(position: $0.position, data: fields($0.data)) }
        let entities = (fixture.value.entities ?? []).enumerated().map { index, node -> NBT in
            guard case .compound(var values) = fields(node) else { return node }
            if index == 1 { values["Pos"] = .list(type: 6, [.double(3.2), .double(1), .double(2.5)]) }
            return .compound(values)
        }
        try StructureFormat.write(
            BlockClipboard(
                dataVersion: fixture.value.dataVersion, size: fixture.value.size, palette: fixture.value.palette, indices: fixture.value.indices,
                objects: objects, entities: entities), to: fixture.file)
        return fixture
    }
}
