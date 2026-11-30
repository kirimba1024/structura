import Document
import Editing
import Formats
import Foundation
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class CopyContentOwnershipTests: XCTestCase {
    func testTrimmedCopyPastesOutsideRootAndPassengerAtTheirShiftedPositions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("outside.nbt")
        let passenger = NBT.compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, 8]),
            "Pos": .list(type: 6, [.double(-0.125), .double(0.875), .double(0.75)]),
            "Foreign": .short(17), "Empty": .list(type: 3, []),
        ])
        let root = NBT.compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, 7]),
            "Pos": .list(type: 6, [.double(-0.25), .double(0.5), .double(0.5)]),
            "Passengers": .list(type: 10, [passenger]), "Foreign": .long(9_007_199_254_740_993),
        ])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air, stone], indices: [0, 1], objects: [], entities: [root])
        try StructureFormat.write(value, to: file)
        let bytes = try Data(contentsOf: file)
        let source = try StructureSource(file: file)
        let (editing, _, _) = try fixture()
        editing.showVirtual(source.clipboard, name: file.lastPathComponent, origin: .zero)
        editing.trimCopyMargins = true
        editing.copy()
        await editing.waitForAction()
        let copy = try XCTUnwrap(editing.clipboard, editing.statusModel.message)
        XCTAssertEqual(copy.size, SIMD3(repeating: 1))
        XCTAssertEqual(copy.state(.zero), stone)
        XCTAssertEqual(editing.clipboardOrigin, .init(x: 1, y: 0, z: 0))
        let copiedRoot = try XCTUnwrap(copy.entities?.first)
        XCTAssertEqual(try EntityTree.position(copiedRoot), SIMD3(-1.25, 0.5, 0.5))
        let copiedPassenger = try XCTUnwrap(copiedRoot["Passengers"]?.items.first)
        XCTAssertEqual(try EntityTree.position(copiedPassenger), SIMD3(-1.125, 0.875, 0.75))

        editing.setApplyImmediately(false)
        editing.paste(stamping: true)
        let target = BlockPosition(x: 6, y: 1, z: 1)
        try editing.stamp(at: target)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.statusModel.message)
        editing.apply()
        await editing.waitForAction()
        let result = try await editing.document.readSelection(BlockSelection(target, target))
        XCTAssertEqual(result.state(.zero), stone)
        let column = try await editing.document.column(target.column)
        let placed = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:pig" })
        XCTAssertEqual(placed.position, SIMD3(4.75, 1.5, 1.5))
        XCTAssertNotEqual(EntityIdentity(placed.data), EntityIdentity(root))
        XCTAssertEqual(placed.data["Foreign"], .long(9_007_199_254_740_993))
        let placedPassenger = try XCTUnwrap(placed.data["Passengers"]?.items.first)
        XCTAssertEqual(try EntityTree.position(placedPassenger), SIMD3(4.875, 1.875, 1.75))
        XCTAssertEqual(placedPassenger["Foreign"], .short(17))
        XCTAssertEqual(placedPassenger["Empty"], .list(type: 3, []))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await editing.finish()
    }

    func testPasteAtOriginalPositionAllowsFirstSaveAndLeavesTheNextStampReady() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        let source = try StructureSource(value: value, file: folder.appendingPathComponent("Untitled.nbt"))
        let backing = DocumentPersistence.structure(source)
        let document = WorldDocument(world: source.file, bounds: source.bounds, persistence: backing) { try backing.source($0) }
        let destination = folder.appendingPathComponent("Restored.nbt")
        var choices = 0
        let editing = EditingSession(
            document: document, structure: source,
            chooseFirstSaveFile: {
                choices += 1
                return destination
            }
        ) { _ in }
        editing.isNewStructure = true
        editing.setApplyImmediately(false)
        let cell = BlockSelection(.zero, .zero)
        editing.select(cell)
        await editing.waitForSelection()
        editing.copy()
        await editing.waitForAction()
        XCTAssertEqual(editing.clipboardOrigin, .zero)
        _ = try await document.fill(cell, with: glass, id: UUID())
        await editing.refreshStatus()
        let before = await document.history()

        editing.choosePointerTool(.paint)
        editing.select(cell)
        editing.pasteAtOriginalPosition()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .zero)
        XCTAssertFalse(editing.placement.followsCursor)
        let pinned = editing.previewHistoryState
        let copy = editing.clipboardTicket
        editing.copy()
        await editing.waitForAction()
        XCTAssertEqual(editing.previewHistoryState, pinned)
        XCTAssertEqual(editing.clipboardTicket, copy)
        editing.apply()
        await editing.waitForAction()
        let accepted = await document.history()
        XCTAssertEqual(accepted.entries.count, before.entries.count + 1)
        XCTAssertEqual(accepted.entries.last?.label, "Paste")
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)

        editing.save()
        await editing.waitForDataChange()
        XCTAssertEqual(choices, 1, editing.statusModel.fileMessage)
        XCTAssertFalse(editing.isNewStructure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.file.path))
        XCTAssertEqual(try StructureFormat.read(destination).state(.zero), stone)

        editing.undo()
        await editing.waitForAction()
        let undone = try await document.readSelection(cell)
        XCTAssertEqual(undone.state(.zero), glass)
        XCTAssertTrue(editing.canPaintStructure)
        try editing.stamp(at: .zero)
        await editing.previewWork.wait()
        XCTAssertNotNil(editing.preview)
        editing.apply()
        await editing.waitForAction()
        let stamped = try await document.readSelection(cell)
        XCTAssertEqual(stamped.state(.zero), stone)
        XCTAssertNil(editing.preview)
        await editing.finish()
    }

    func testNewClipboardDoesNotChangeThePreviousPaintStampOptions() async throws {
        let (editing, directory, point) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        editing.select(BlockSelection(point, point))
        await editing.waitForSelection()
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        let stamp = editing.placement.stamp
        _ = editing.placement.setContents(blocks: true, creatures: false)
        editing.copy()
        await editing.waitForAction()
        let before = try XCTUnwrap(stamp?.clipboard)
        let after = try XCTUnwrap(editing.placement.stamp?.clipboard)
        XCTAssertTrue(after.hasSameBlocks(as: before))
        XCTAssertEqual(after.objects, before.objects)
        XCTAssertEqual(after.entities, before.entities)
        XCTAssertFalse(editing.placement.creatures)
        editing.paste(stamping: true)
        XCTAssertTrue(editing.placement.creatures)
    }

    func testCopyAndPasteKeepTheWholeNewSelectionAndRepeatInBothApplyModes() async throws {
        for virtual in [false, true] {
            for immediate in [false, true] {
                for contents in [(false, true), (true, false)] {
                    let (editing, directory, point) = try fixture()
                    let region = BlockSelection(point, point)
                    let source = try await editing.document.readSelection(region)
                    if virtual { editing.showVirtual(source, name: "Copied selection", origin: point) } else { editing.select(region) }
                    await editing.waitForSelection()
                    _ = editing.placement.setContents(blocks: contents.0, creatures: contents.1)
                    editing.setApplyImmediately(immediate)
                    editing.copy()
                    await editing.waitForAction()
                    editing.paste(stamping: true)
                    XCTAssertTrue(editing.canPaintStructure, editing.statusModel.message)
                    XCTAssertNil(editing.preview)
                    XCTAssertTrue(editing.placement.blocks)
                    XCTAssertTrue(editing.placement.creatures)
                    XCTAssertEqual(editing.placement.stamp?.label, "Paste")
                    for x in [6, 10] {
                        try editing.stamp(at: .init(x: x, y: 1, z: 1))
                        await editing.waitForAction()
                        await editing.previewWork.wait()
                        if !immediate {
                            XCTAssertNotNil(editing.preview, editing.previewDetail)
                            editing.apply()
                            await editing.waitForAction()
                        }
                        XCTAssertNil(editing.preview)
                        XCTAssertTrue(editing.canPaintStructure)
                        let target = try await editing.document.readSelection(BlockSelection(.init(x: x, y: 1, z: 1), .init(x: x, y: 1, z: 1)))
                        XCTAssertEqual(target.state(.zero), source.state(.zero))
                        XCTAssertEqual(target.objects.first?.data["Foreign"], .long(9_007_199_254_740_993))
                        XCTAssertEqual(target.objects.first?.data["ForeignEmpty"], .list(type: 4, []))
                        XCTAssertEqual(target.entities?.first?["Foreign"], .long(41))
                    }
                    let current = try await editing.document.readSelection(region)
                    XCTAssertEqual(current.entities, source.entities)
                    XCTAssertEqual(current.objects, source.objects)
                    let loaded = try await editing.document.column(point.column)
                    let column = try XCTUnwrap(loaded)
                    XCTAssertEqual(column.entities.count, 3)
                    XCTAssertEqual(Set(column.entities.compactMap { EntityIdentity($0.data) }).count, 3)
                    let history = await editing.document.history()
                    XCTAssertEqual(history.entries.map(\.label), ["Paste", "Paste"])
                    let accepted = await editing.document.snapshot().stateDigest
                    editing.undo()
                    await editing.waitForAction()
                    editing.redo()
                    await editing.waitForAction()
                    let restored = await editing.document.snapshot().stateDigest
                    XCTAssertEqual(restored, accepted)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
                    await editing.finish()
                }
            }
        }
    }

    func testMoveDoesNotInheritAnEarlierCopyContentFilterAndPreservesIdentity() async throws {
        for contents in [(false, true), (true, false)] {
            let (editing, directory, point) = try fixture()
            let region = BlockSelection(point, point)
            let loaded = try await editing.document.column(point.column)
            let initial = try XCTUnwrap(loaded)
            let original = await editing.document.snapshot().stateDigest
            editing.select(region)
            await editing.waitForSelection()
            _ = editing.placement.setContents(blocks: contents.0, creatures: contents.1)
            editing.copy(.move)
            await editing.waitForAction()
            XCTAssertTrue(try XCTUnwrap(editing.preview?.placement).blocks)
            XCTAssertTrue(try XCTUnwrap(editing.preview?.placement).creatures)
            XCTAssertTrue(editing.movePreview(to: .init(x: 6, y: 1, z: 1)))
            await editing.previewWork.wait()
            editing.apply()
            await editing.waitForAction()
            let cleared = try await editing.document.readSelection(region)
            XCTAssertEqual(cleared.state(.zero), .air)
            XCTAssertTrue(cleared.objects.isEmpty)
            XCTAssertTrue((cleared.entities ?? []).isEmpty)
            let result = try await editing.document.column(point.column)
            let moved = try XCTUnwrap(result)
            XCTAssertEqual(moved.entities.count, 1)
            XCTAssertEqual(moved.entities.first.map { EntityIdentity($0.data) }, initial.entities.first.map { EntityIdentity($0.data) })
            XCTAssertEqual(moved.entities.first?.position, SIMD3(6.25, 1, 1.75))
            XCTAssertEqual(moved.blockEntities.first?.position, BlockPosition(x: 6, y: 1, z: 1))
            XCTAssertEqual(moved.blockEntities.first?.data["ForeignEmpty"], .list(type: 4, []))
            editing.undo()
            await editing.waitForAction()
            let restored = await editing.document.snapshot().stateDigest
            XCTAssertEqual(restored, original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
            await editing.finish()
        }
    }

    func testPauseKeepsReadyFeedbackAndPinnedCopyButCancelsAnUnreleasedGesture() async throws {
        let (editing, directory, point) = try fixture()
        editing.select(BlockSelection(point, point))
        await editing.waitForSelection()
        let original = await editing.document.snapshot().stateDigest
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        let value = try XCTUnwrap(editing.paintClipboard)
        let hint = EditProposal.placement(PlacementPlan(clipboard: value, origin: .init(x: 6, y: 1, z: 1)))
        editing.placement.hint = hint
        editing.pauseBackgroundWork()
        XCTAssertEqual(editing.placement.hint?.extent, hint.extent)
        XCTAssertTrue(editing.canPaintStructure)
        editing.setPlacementCoordinate(.x, to: 6)
        let pinned = try XCTUnwrap(editing.preview?.placement)
        XCTAssertTrue(editing.placement.pinnedCopy)
        editing.pauseBackgroundWork()
        XCTAssertEqual(editing.preview?.placement?.origin, pinned.origin)
        XCTAssertTrue(editing.placement.pinnedCopy)
        editing.cancel()
        XCTAssertTrue(editing.placement.beginStructureStroke())
        editing.placement.hint = hint
        editing.pauseBackgroundWork()
        XCTAssertNil(editing.placement.hint)
        XCTAssertFalse(editing.placement.drawingStructureStroke)
        XCTAssertFalse(editing.placement.pinnedCopy)
        editing.releaseStructureStroke(BlockRay(origin: SIMD3(6.5, 8, 1.5), direction: SIMD3(0, -1, 0)))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let current = await editing.document.snapshot().stateDigest
        XCTAssertEqual(current, original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        await editing.finish()
    }

    func testNewMoveRotateAndMirrorCaptureAllContentsAfterEarlierCopyExclusionsInBothApplyModes() async throws {
        for contents in [(false, true), (true, false)] {
            for operation in ["Move", "Rotate", "Mirror"] {
                for immediate in [false, true] {
                    let (editing, directory, point) = try fixture()
                    let region = BlockSelection(point, point)
                    let original = await editing.document.snapshot().stateDigest
                    let source = try await editing.document.readSelection(region)
                    editing.select(region)
                    await editing.waitForSelection()
                    editing.copy()
                    await editing.waitForAction()
                    editing.paste(stamping: true)
                    editing.setPlacement(blocks: contents.0, creatures: contents.1)
                    editing.select(region)
                    await editing.waitForSelection()
                    let destination = BlockPosition(x: 6, y: 1, z: 1)
                    switch operation {
                    case "Rotate": editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
                    case "Mirror": editing.blockTransform.mirror(around: .x, in: editing)
                    default: break
                    }
                    editing.blockTransform.move(destination, in: editing)
                    await editing.blockTransform.waitUntilIdle()
                    await editing.previewWork.wait()
                    let plan = try XCTUnwrap(editing.preview?.placement, editing.statusModel.message)
                    XCTAssertTrue(plan.blocks)
                    XCTAssertTrue(plan.creatures)
                    XCTAssertTrue(editing.placement.blocks)
                    XCTAssertTrue(editing.placement.creatures)
                    editing.blockTransform.finish(in: editing, immediately: immediate)
                    await editing.blockTransform.waitUntilIdle()
                    await editing.waitForAction()
                    if !immediate {
                        editing.apply()
                        await editing.waitForAction()
                    }
                    let cleared = try await editing.document.readSelection(region)
                    let moved = try await editing.document.readSelection(.init(destination, destination))
                    XCTAssertEqual(cleared.state(.zero), .air)
                    XCTAssertTrue(cleared.objects.isEmpty)
                    XCTAssertTrue((cleared.entities ?? []).isEmpty)
                    XCTAssertEqual(moved.state(.zero)?.name, "minecraft:chest")
                    XCTAssertEqual(moved.objects.first?.data["Foreign"], .long(9_007_199_254_740_993))
                    XCTAssertEqual(moved.objects.first?.data["ForeignEmpty"], .list(type: 4, []))
                    XCTAssertEqual(moved.entities?.count, 1)
                    XCTAssertEqual(moved.entities?.first?["UUID"], source.entities?.first?["UUID"])
                    XCTAssertEqual(moved.entities?.first?["Foreign"], .long(41))
                    let accepted = await editing.document.snapshot().stateDigest
                    editing.undo()
                    await editing.waitForAction()
                    let undone = await editing.document.snapshot().stateDigest
                    XCTAssertEqual(undone, original)
                    editing.redo()
                    await editing.waitForAction()
                    let redone = await editing.document.snapshot().stateDigest
                    XCTAssertEqual(redone, accepted)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
                    await editing.finish()
                }
            }
        }
    }

    func testScopedMirrorKeepsTheOriginalSignForTheSamePoseCompatibilityCheck() async throws {
        let (editing, _, _) = try fixture()
        let point = BlockPosition(x: 10, y: 4, z: 10)
        let sign = BlockState(name: "minecraft:oak_sign", properties: ["rotation": "0"])
        let pig = try EntityCreation(identifier: "minecraft:pig").build(at: SIMD3(0.25, 0.25, 0.5), dataVersion: 3955)
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [sign], indices: [0, 0, 0], objects: [], entities: [pig])
        editing.retainClipboard(value)
        editing.paste(followCursor: false)
        editing.movePreview(to: point)
        editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.origin, point)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size, SIMD3(1, 1, 3))
        editing.setPlacement(blocks: false)
        editing.blockTransform.mirror(around: .y, in: editing)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let mirrored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(mirrored.origin, point)
        XCTAssertFalse(mirrored.blocks)
        XCTAssertEqual(mirrored.clipboard.entities?.count, 1)
        XCTAssertTrue(editing.canApplyPreview)

        editing.setPlacement(blocks: true)
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.contentID, mirrored.contentID)
        XCTAssertTrue(editing.statusModel.actionError?.contains("No supported orientation for minecraft:oak_sign") == true, editing.statusModel.message)
        XCTAssertTrue(editing.canApplyPreview)

        editing.blockTransform.mirror(around: .y, in: editing)
        await editing.waitForAction()
        editing.setPlacement(blocks: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let restored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertTrue(restored.blocks)
        XCTAssertEqual(restored.origin, point)
        XCTAssertEqual(restored.clipboard.state(.zero)?.name, sign.name)
        XCTAssertEqual(restored.clipboard.size, SIMD3(1, 1, 3))
        await editing.finish()
    }

    func testExplicitCopyContentsSurviveTransformsMovesAndQueuedChangesThroughApplyUndoRedo() async throws {
        for contents in [(false, true), (true, false)] {
            let (editing, directory, point) = try fixture()
            let region = BlockSelection(point, point)
            let original = await editing.document.snapshot().stateDigest
            editing.select(region)
            await editing.waitForSelection()
            editing.copy()
            await editing.waitForAction()
            editing.paste(stamping: true)
            editing.setPlacementCoordinate(.x, to: 6)
            editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            let orientation = editing.blockTransform.rotation
            editing.setPlacement(blocks: contents.0, creatures: contents.1)
            XCTAssertEqual(editing.blockTransform.rotation, orientation)
            for _ in 0..<2 {
                editing.blockTransform.mirror(around: .x, in: editing)
                await editing.blockTransform.waitUntilIdle()
                editing.blockTransform.move(.init(x: 8, y: 1, z: 1), in: editing)
                await editing.blockTransform.waitUntilIdle()
                editing.blockTransform.turn(around: .y, quarters: 1, in: editing)
                await editing.blockTransform.waitUntilIdle()
                await editing.previewWork.wait()
                XCTAssertEqual(editing.preview?.placement?.blocks, contents.0)
                XCTAssertEqual(editing.preview?.placement?.creatures, contents.1)
            }
            editing.blockTransform.mirror(around: .z, in: editing)
            editing.setPlacement(blocks: !contents.0, creatures: !contents.1)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            editing.setPlacement(blocks: contents.0, creatures: contents.1)
            editing.blockTransform.move(.init(x: 8, y: 1, z: 1), in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.preview?.placement?.blocks, contents.0)
            XCTAssertEqual(editing.preview?.placement?.creatures, contents.1)
            editing.apply()
            await editing.waitForAction()
            let destination = try await editing.document.readSelection(.init(.init(x: 8, y: 1, z: 1), .init(x: 8, y: 1, z: 1)))
            XCTAssertEqual(destination.state(.zero)?.name, contents.0 ? "minecraft:chest" : "minecraft:air")
            XCTAssertEqual(destination.objects.count, contents.0 ? 1 : 0)
            XCTAssertEqual(destination.entities?.count ?? 0, contents.1 ? 1 : 0)
            let loaded = try await editing.document.column(point.column)
            XCTAssertEqual(loaded?.entities.count, contents.1 ? 2 : 1)
            let accepted = await editing.document.snapshot().stateDigest
            editing.undo()
            await editing.waitForAction()
            let undone = await editing.document.snapshot().stateDigest
            XCTAssertEqual(undone, original)
            editing.redo()
            await editing.waitForAction()
            let redone = await editing.document.snapshot().stateDigest
            XCTAssertEqual(redone, accepted)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
            await editing.finish()
        }
    }

    private func fixture() throws -> (EditingSession, URL, BlockPosition) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let chest = BlockState(name: "minecraft:chest", properties: ["facing": "north", "type": "single", "waterlogged": "false"])
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[1 + 16 + 256] = 1
        let object = BlockEntity(
            position: point,
            data: .compound([
                "id": .string("minecraft:chest"), "Items": .list(type: 10, []),
                "Foreign": .long(9_007_199_254_740_993), "ForeignEmpty": .list(type: 4, []),
            ])
        ).moved(to: point)
        let entity = NBT.compound([
            "id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(1.25), .double(1), .double(1.75)]),
            "Foreign": .long(41),
        ])
        let column = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, chest], indices: indices)], sourceBytes: 0, fingerprint: 0,
            entities: try WorldEntity.read(.list(type: 10, [entity])), blockEntities: [object])
        let document = WorldDocument(world: directory) { target in
            target == column.address ? DocumentSource(column: column, digest: Data([1])) : nil
        }
        return (EditingSession(document: document) { _ in }, directory, point)
    }
}
