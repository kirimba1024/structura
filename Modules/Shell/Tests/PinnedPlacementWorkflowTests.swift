import AppKit
import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PinnedPlacementWorkflowTests: XCTestCase {
    func testCopyMenuAndShortcutKeepThePinnedPasteUntilApplyOrCancel() async throws {
        _ = NSApplication.shared
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        editing.select(BlockSelection(chest, chest + SIMD3(1, 0, 0)))
        session.copySelection()
        await editing.waitForAction()
        session.setApplyImmediately(false)
        let menus = ApplicationMenu(session: session, includesSections: false)
        let edit = NSMenu(title: "Edit")
        menus.edit(edit, textEditor: nil)
        let copy = try XCTUnwrap(edit.item(withTitle: "Copy selection") as? CommandMenuItem)
        let action = try XCTUnwrap(copy.action)
        let shortcut = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
        XCTAssertTrue(copy.validateMenuItem(copy))

        for applying in [true, false] {
            session.pasteClipboard()
            await fixture.pinStructure(fixture.ray(10.5), in: editing)
            editing.setPlacementCoordinate(.x, to: applying ? 12 : 16)
            await editing.previewWork.wait()
            let preview = editing.previewHistoryState
            let clipboard = try XCTUnwrap(session.application.clipboard?.id)
            menus.menuWillOpen(edit)
            edit.update()
            XCTAssertFalse(copy.validateMenuItem(copy))
            XCTAssertEqual(copy.toolTip, "Apply or cancel the current preview first")
            _ = copy.perform(action, with: copy)
            _ = edit.performKeyEquivalent(with: shortcut)
            editing.copy()
            await editing.waitForAction()
            XCTAssertEqual(editing.previewHistoryState, preview)
            XCTAssertEqual(session.application.clipboard?.id, clipboard)

            if applying { editing.apply() } else { editing.cancel() }
            await editing.waitForAction()
            XCTAssertNil(editing.preview)
            edit.update()
            XCTAssertTrue(copy.validateMenuItem(copy))
            if applying {
                XCTAssertTrue(edit.performKeyEquivalent(with: shortcut))
            } else {
                _ = copy.perform(action, with: copy)
            }
            await editing.waitForAction()
            XCTAssertNotEqual(session.application.clipboard?.id, clipboard)
        }
        await session.shutdown()
    }

    func testClipboardClickPinsXYZAndRotationUntilApplyThenFollowsTheNextTarget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let chest = BlockPosition(x: 5, y: 1, z: 5)
        editing.select(BlockSelection(chest, chest + SIMD3(1, 0, 0)))
        session.copySelection()
        await editing.waitForAction()
        session.setApplyImmediately(false)
        session.pasteClipboard()
        let ray = fixture.ray(10.5)
        await fixture.pinStructure(ray, in: editing)
        XCTAssertFalse(editing.placement.followsCursor)
        XCTAssertTrue(session.canManipulateScene)
        XCTAssertNil(editing.preview?.placement?.source)
        let pinned = try XCTUnwrap(editing.preview?.placement?.origin)
        editing.trackPlacement(fixture.ray(20.5))
        await editing.placement.waitForTracking()
        XCTAssertEqual(editing.preview?.placement?.origin, pinned)
        let viewport = viewport(in: session)
        viewport.gizmo.started?()
        viewport.gizmo.move?(.x, SIMD3(12, 2, 3))
        viewport.gizmo.finished?()
        await editing.blockTransform.waitUntilIdle()
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 12, y: 2, z: 3))
        viewport.gizmo.started?()
        viewport.gizmo.rotateBlocks?(.y, 1)
        viewport.gizmo.finished?()
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(prepared.clipboard.size, SIMD3(1, 1, 2))
        XCTAssertEqual(prepared.clipboard.objects.first?.data["CustomChest"], .long(99))
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        editing.apply()
        await editing.waitForAction()
        let placed = try await editing.document.readSelection(prepared.selection)
        XCTAssertEqual(placed.state(try XCTUnwrap(placed.objects.first?.position))?.name, "minecraft:chest")
        XCTAssertEqual(placed.objects.first?.data["CustomChest"], .long(99))
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)
        XCTAssertTrue(EditorCommand.save.enabled(in: session))
        XCTAssertTrue(EditorCommand.undo.enabled(in: session))
        XCTAssertFalse(EditorCommand.apply.enabled(in: session))
        XCTAssertNotNil(editing.paintClipboard)
        let nextRay = fixture.ray(22.5)
        await fixture.pinStructure(nextRay, in: editing)
        XCTAssertFalse(editing.placement.followsCursor)
        let next = try XCTUnwrap(editing.preview?.placement)
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 2)
        editing.cancel()
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(next.selection)
        XCTAssertTrue(undone.objects.isEmpty)
        let kept = try await editing.document.readSelection(prepared.selection)
        XCTAssertEqual(kept.objects.first?.data["CustomChest"], .long(99))
        editing.redo()
        await editing.waitForAction()
        let redone = try await editing.document.readSelection(next.selection)
        XCTAssertEqual(redone.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testImportPasteAndIsolatePinTheSameCopyAndKeepItsAnchorAfterRotation() async throws {
        for entry in ["paste", "import", "isolate"] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            session.setApplyImmediately(false)
            let source = BlockSelection(.init(x: 5, y: 1, z: 5), .init(x: 7, y: 1, z: 5))
            let value = try await editing.document.readSelection(source)
            if entry == "import" {
                let input = fixture.root.appendingPathComponent("copy.nbt")
                try StructureFormat.write(value, to: input)
                session.pasteStructure(from: input)
                await editing.settleCurrentAction()
            } else {
                editing.select(source)
                if entry == "paste" {
                    session.copySelection()
                    await editing.waitForAction()
                    session.pasteClipboard()
                } else {
                    session.isolateSelection()
                    await session.workshop.waitUntilReady()
                    try await session.workshop.placeInDocument()
                }
            }
            let anchor = editing.placementAnchor
            let copied = try XCTUnwrap(editing.paintClipboard)
            await fixture.pinStructure(fixture.ray(12.5), in: editing)
            XCTAssertTrue(session.canManipulateScene, entry)
            editing.transformAxis = .y
            editing.transform(mirror: false)
            await editing.blockTransform.waitUntilIdle()
            let expectedAnchor = BlockTransform(axis: .y, mirror: false).point(anchor, size: copied.size)
            XCTAssertEqual(editing.placementAnchor, expectedAnchor, entry)
            editing.apply()
            await editing.waitForAction()
            XCTAssertTrue(editing.canPaintStructure, entry)
            editing.trackPlacement(fixture.ray(24.5))
            await editing.placement.waitForTracking()
            XCTAssertEqual(editing.placement.hint?.extent.lower, BlockPosition(x: 24, y: 1, z: 2) - expectedAnchor, entry)
            editing.cancel()
            XCTAssertNotNil(editing.paintClipboard, entry)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1, entry)
            await session.shutdown()
        }
    }

    func testEntityCopyKeepsFractionalXYZFacingPassengersAndFreshIdentitiesAcrossTwoPlacements() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let passenger = NBT.compound([
            "id": .string("minecraft:chicken"), "UUID": .ints([11, 12, 13, 14]),
            "Pos": .list(type: 6, [.double(0.25), .double(0.5), .double(0.75)]), "Foreign": .list(type: 4, []),
        ])
        let node = NBT.compound([
            "id": .string("minecraft:cow"), "UUID": .ints([21, 22, 23, 24]),
            "Pos": .list(type: 6, [.double(0.25), .double(0), .double(0.75)]),
            "Rotation": .list(type: 5, [.float(0), .float(0)]), "Passengers": .list(type: 10, [passenger]),
            "Foreign": .long(9_007_199_254_740_993),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [],
            entities: [node], entityScope: .entity)
        session.setApplyImmediately(false)
        try session.placeCopy(value, blocks: false, creatures: true)
        await fixture.pinStructure(fixture.ray(10.125), in: editing)
        XCTAssertEqual(editing.preview?.placement?.position, SIMD3(10.125, 1, 2.5))
        let viewport = viewport(in: session)
        for axis in BlockAxis.allCases {
            viewport.gizmo.started?()
            viewport.gizmo.move?(axis, SIMD3(12.375, 2.25, 3.625))
            viewport.gizmo.finished?()
        }
        viewport.gizmo.started?()
        viewport.gizmo.rotate?(SIMD2(90, 0))
        viewport.gizmo.finished?()
        let adjusted = try XCTUnwrap(editing.preview?.displayedEntity)
        XCTAssertEqual(adjusted.position, SIMD3(12.375, 2.25, 3.625))
        XCTAssertEqual(adjusted.yaw, 90)
        XCTAssertEqual(adjusted.data["Foreign"], node["Foreign"])
        XCTAssertEqual(adjusted.data["Passengers"]?.items.first?["Foreign"], .list(type: 4, []))
        await editing.previewWork.wait()
        XCTAssertNil(editing.previewFailure)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        editing.apply()
        await editing.waitForAction()
        let firstColumn = try await editing.document.column(.init(x: 0, z: 0))
        let first = try XCTUnwrap(firstColumn?.entities.first { $0.data["Foreign"] == node["Foreign"] })
        XCTAssertEqual(first.position, adjusted.position)
        XCTAssertNotEqual(EntityIdentity(first.data), EntityIdentity(node))
        XCTAssertNotEqual(EntityIdentity(try XCTUnwrap(first.data["Passengers"]?.items.first)), EntityIdentity(passenger))
        let nextRay = fixture.ray(22.125)
        await fixture.pinStructure(nextRay, in: editing)
        editing.apply()
        await editing.waitForAction()
        let secondColumn = try await editing.document.column(.init(x: 1, z: 0))
        let second = try XCTUnwrap(secondColumn?.entities.first { $0.data["Foreign"] == node["Foreign"] })
        XCTAssertEqual(second.yaw, 90)
        XCTAssertNotEqual(EntityIdentity(first.data), EntityIdentity(second.data))
        XCTAssertNotEqual(first.data["Passengers"]?.items.first?["UUID"], second.data["Passengers"]?.items.first?["UUID"])
        editing.cancel()
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertFalse(undone?.entities.contains { $0.data["Foreign"] == node["Foreign"] } == true)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testEntitySetMovesAndTurnsTogetherWithoutUsingThePreviouslySelectedEntity() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let originals = try WorldEntity.read(.list(type: 10, try XCTUnwrap(fixture.value.entities)), dataVersion: fixture.value.dataVersion)
        editing.select(try XCTUnwrap(originals.first))
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [BlockClipboard.omitted, BlockClipboard.omitted], objects: [],
            entities: try EntityTree.translated(originals.map(\.data), by: SIMD3(-2, -1, -2), scope: .entity), entityScope: .entity)
        session.setApplyImmediately(false)
        try session.placeCopy(value, blocks: false, creatures: true)
        await fixture.pinStructure(fixture.ray(10.125), in: editing)
        XCTAssertNil(editing.preview?.displayedEntity)
        XCTAssertNil(session.entityTransform.pose(in: session))
        let viewport = viewport(in: session)
        viewport.gizmo.started?()
        viewport.gizmo.move?(.x, SIMD3(12, 2, 3))
        viewport.gizmo.finished?()
        await editing.blockTransform.waitUntilIdle()
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, .init(x: 12, y: 2, z: 3))
        viewport.gizmo.started?()
        viewport.gizmo.rotateBlocks?(.y, 1)
        viewport.gizmo.finished?()
        await editing.blockTransform.waitUntilIdle()
        let prepared = try XCTUnwrap(editing.preview?.placement)
        let nodes = try XCTUnwrap(prepared.clipboard.entities)
        let relative = try EntityTree.position(nodes[1]) - EntityTree.position(nodes[0])
        XCTAssertEqual(abs(relative.z), 0.7, accuracy: 0.000001)
        XCTAssertEqual(relative.x, 0, accuracy: 0.000001)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.entities.count, 4)
        for source in originals { XCTAssertTrue(column?.entities.contains(source) == true) }
        XCTAssertEqual(Set(column?.entities.compactMap { EntityIdentity($0.data) } ?? []).count, 4)
        editing.cancel()
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(restored?.entities, originals)
        await session.shutdown()
    }

    func testAttachedEntityCopyUsesItsOwnFacingAndItemRollUntilApply() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let node = NBT.compound([
            "id": .string("minecraft:item_frame"), "UUID": .ints([31, 32, 33, 34]), "Facing": .byte(5), "ItemRotation": .byte(2),
            "TileX": .int(0), "TileY": .int(0), "TileZ": .int(0), "Foreign": .list(type: 4, []),
            "Pos": .list(type: 6, [.double(0.03125), .double(0.5), .double(0.5)]),
        ])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [],
            entities: [node], entityScope: .entity)
        session.setApplyImmediately(false)
        try session.placeCopy(value, blocks: false, creatures: true)
        await fixture.pinStructure(fixture.ray(10.5), in: editing)
        session.entityTransform.turn(.x, quarters: 1, in: session)
        let turned = try XCTUnwrap(editing.preview?.displayedEntity)
        XCTAssertEqual(turned.data["Facing"], .byte(5))
        XCTAssertEqual(turned.data["ItemRotation"], .byte(4))
        XCTAssertEqual(turned.data["Foreign"], .list(type: 4, []))
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let placed = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:item_frame" })
        XCTAssertEqual(placed.data["ItemRotation"], .byte(4))
        XCTAssertNotEqual(EntityIdentity(placed.data), EntityIdentity(node))
        XCTAssertTrue(editing.canPaintStructure)
        await session.shutdown()
    }

    private func viewport(in session: DocumentSession) -> MetalViewport {
        session.startSelecting()
        session.input.active = true
        session.input.prefersLook = false
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        session.input.active = true
        session.input.prefersLook = false
        viewport.updateGizmo(camera: CameraSnapshot(position: SIMD3(20, 15, -10), forward: SIMD3(-0.2, -0.3, 1), aspect: 4.0 / 3, inputAt: nil))
        XCTAssertFalse(viewport.gizmo.handles.isEmpty)
        return viewport
    }
}

extension EditorFeedbackFixture {
    func pinStructure(_ ray: BlockRay, in editing: EditingSession) async {
        XCTAssertTrue(editing.beginStructureStroke(ray))
        editing.releaseStructureStroke(ray)
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        await editing.rotationWork.wait()
        XCTAssertTrue(editing.preview?.isPlacement == true)
    }
}
