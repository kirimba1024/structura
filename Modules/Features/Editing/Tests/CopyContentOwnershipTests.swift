import Document
import Editing
import Foundation
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class CopyContentOwnershipTests: XCTestCase {
    func testDuplicateKeepsTheWholeNewSelectionAndRepeatsInBothApplyModes() async throws {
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
                    editing.copy(.duplicate)
                    await editing.waitForAction()
                    XCTAssertTrue(editing.canPaintStructure, editing.statusModel.message)
                    XCTAssertNil(editing.preview)
                    XCTAssertTrue(editing.placement.blocks)
                    XCTAssertTrue(editing.placement.creatures)
                    XCTAssertEqual(editing.placement.stamp?.label, "Duplicate")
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
                    XCTAssertEqual(history.entries.map(\.label), ["Duplicate", "Duplicate"])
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
        editing.copy(.duplicate)
        await editing.waitForAction()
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
                    editing.copy(.duplicate)
                    await editing.waitForAction()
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

    func testExplicitCopyContentsSurviveTransformsMovesAndQueuedChangesThroughApplyUndoRedo() async throws {
        for contents in [(false, true), (true, false)] {
            let (editing, directory, point) = try fixture()
            let region = BlockSelection(point, point)
            let original = await editing.document.snapshot().stateDigest
            editing.select(region)
            await editing.waitForSelection()
            editing.copy(.duplicate)
            await editing.waitForAction()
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
