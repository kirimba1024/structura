import Analysis
import AppKit
import Formats
import Maps
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class CurrentInteractionTests: XCTestCase {
    func testMapClickIsImmediateAndDragNeverClicks() throws {
        let input = MapScrollInput.Control(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        var clicks: [(Int, Bool)] = []
        input.click = { _, _, count, flags in clicks.append((count, flags.contains(.shift))) }
        func event(_ type: NSEvent.EventType, _ count: Int = 1) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: .zero, modifierFlags: [.shift], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: count,
                    pressure: 0))
        }
        input.mouseEvent(try event(.leftMouseDown), at: CGPoint(x: 10, y: 10))
        input.mouseEvent(try event(.leftMouseUp), at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(clicks.count, 1)
        XCTAssertEqual(clicks[0].0, 1)
        XCTAssertTrue(clicks[0].1)
        input.mouseEvent(try event(.leftMouseDown, 2), at: CGPoint(x: 10, y: 10))
        input.mouseEvent(try event(.leftMouseUp, 2), at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(clicks.count, 2)
        XCTAssertEqual(clicks[1].0, 2)
        input.mouseEvent(try event(.leftMouseDown), at: CGPoint(x: 10, y: 10))
        input.mouseEvent(try event(.leftMouseDragged), at: CGPoint(x: 20, y: 10))
        input.mouseEvent(try event(.leftMouseUp), at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(clicks.count, 2)
    }

    func testTabAndOptionTransitionsDiscardSyntheticAndStaleMotion() {
        var input = ViewportInput()
        input.active = true
        input.optionHeld = true
        XCTAssertFalse(input.looking)
        XCTAssertTrue(input.canSelect)
        input.optionHeld = false
        XCTAssertTrue(input.looking)
        XCTAssertFalse(input.canSelect)
        var motion = PointerMotion()
        for transition in 0..<10 {
            let time = Double(transition) * 10
            motion.begin(at: time)
            XCTAssertFalse(motion.accept(time - 0.1, dx: 1000, dy: 1000))
            XCTAssertFalse(motion.accept(time + 0.01, dx: 500, dy: 500))
            XCTAssertFalse(motion.accept(time + 0.02, dx: 1000, dy: -500))
            XCTAssertTrue(motion.accept(time + 0.03, dx: 2, dy: -1))
            motion.end()
            XCTAssertFalse(motion.accept(time + 0.04, dx: 1000, dy: 1000))
        }
    }

    func testLookAtCameraSeparatesImmediateInputFromAcceptanceAndSaving() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let cow = try XCTUnwrap(column?.entities.first)
        editing.select(cow)
        await editing.waitForSelection()
        editing.setApplyImmediately(false)
        let started = Date()
        session.entityTransform.look(at: cow.position + SIMD3(4, 3, -7), in: session)
        let inputMilliseconds = Date().timeIntervalSince(started) * 1000
        XCTAssertNotNil(editing.preview)
        let before = await editing.document.history()
        XCTAssertEqual(before.entries.count, 0)
        let accepting = Date()
        editing.apply()
        await editing.waitForAction()
        let acceptedMilliseconds = Date().timeIntervalSince(accepting) * 1000
        XCTAssertTrue(editing.statusModel.isDirty)
        let after = await editing.document.history()
        XCTAssertEqual(after.entries.count, 1)
        XCTAssertNotEqual(editing.selectedEntity?.data["Rotation"], cow.data["Rotation"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, cow)
        let timing = XCTAttachment(string: "LOOK_AT_CAMERA input_ms=\(inputMilliseconds) accept_ms=\(acceptedMilliseconds)")
        timing.name = "Look at camera phases"
        timing.lifetime = .keepAlways
        add(timing)
        await session.shutdown()
    }

    func testSelectedAnimalHasTransformWithoutModeButtonAndCommitsOneGesture() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let cow = try XCTUnwrap(column?.entities.first)
        editing.select(cow)
        await editing.waitForSelection()
        await editing.selectionModel.information.wait()
        XCTAssertNotNil(editing.selectionModel.selectedShape)
        XCTAssertNotNil(session.entityTransform.pose(in: session))
        XCTAssertTrue(session.entityTransform.supportsPitch(in: session))
        editing.brushModel.applyImmediately = true
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        for angle in [15.0, 30, 45] {
            pose.yaw = angle
            pose.position.x = cow.position.x + angle / 100
            session.entityTransform.update(pose, in: session)
        }
        let revision = await editing.document.status().revision
        XCTAssertEqual(revision, 0)
        XCTAssertFalse(try XCTUnwrap(editing.overlay).showsBounds)
        session.entityTransform.finishGesture(in: session)
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectedEntity?.yaw, 45)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertNotNil(session.entityTransform.pose(in: session))
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, cow)
        await session.shutdown()
    }

    func testIsometricIgnoresSingleClicksAndTeleportsToTerrainWithoutSelectingTheAnimal() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(cow)
        session.openMap(.top)
        session.maps.chooseMode(.isometric)
        await session.maps.waitUntilIdle()
        let navigation = MapIsometricNavigation()
        let camera = session.camera.position
        let selection = editing.selection
        let before = await editing.document.status()
        let history = await editing.document.history()
        navigation.click(fixture.ray(2.1), in: session, count: 1)
        await navigation.waitUntilIdle()
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertTrue(session.maps.shown)
        XCTAssertEqual(editing.selectedEntity, cow)
        navigation.click(fixture.ray(2.1), in: session, count: 2)
        await navigation.waitUntilIdle()
        XCTAssertEqual(session.camera.position, SIMD3(2.5, 2, 2.5))
        XCTAssertFalse(session.maps.shown)
        XCTAssertTrue(session.showsScene)
        XCTAssertEqual(editing.selectedEntity, cow)
        XCTAssertEqual(editing.selection, selection)
        let after = await editing.document.status()
        XCTAssertEqual(after.revision, before.revision)
        let afterHistory = await editing.document.history()
        XCTAssertEqual(afterHistory.entries.count, history.entries.count)
        await session.shutdown()
    }

    func testMapEntityTeleportUsesSavedDepthWithoutSurfaceResolution() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.openMap(.top)
        await session.maps.waitUntilIdle()
        let entity = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:chest_minecart"), "UUID": .ints([8, 7, 6, 5]),
                            "Pos": .list(type: 6, [.double(5), .double(-40), .double(5)]),
                        ])
                    ])
            ).first)
        let marker = MapEntity(name: "Chest Minecart", position: .init(x: 5, y: -40, z: 5), entity: entity)
        session.teleportMapEntity(marker)
        XCTAssertLessThan(session.camera.position.y, -35)
        XCTAssertFalse(session.maps.shown)
        XCTAssertTrue(session.showsScene)
        await session.shutdown()
    }

    func testPureFluidsAreSelectedOnlyWithFluidPicking() async throws {
        for fluid in [
            BlockState(name: "minecraft:water", properties: [:]), .init(name: "minecraft:lava", properties: [:]),
            .init(name: "minecraft:bubble_column", properties: ["drag": "false"]), .init(name: "minecraft:bubble_column", properties: ["drag": "true"]),
        ] {
            let palette = [BlockState.air, BlockState(name: "minecraft:stone", properties: [:]), fluid]
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[BlockPosition(x: 2, y: 1, z: 2).index] = 1
            indices[BlockPosition(x: 2, y: 2, z: 2).index] = 2
            let column = ChunkColumn(
                address: .init(x: 0, z: 0), dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: palette, indices: indices)], sourceBytes: 0,
                fingerprint: 0)
            var ray = BlockRay(origin: SIMD3(2.5, 6, 2.5), direction: SIMD3(0, -1, 0))
            let ordinary = try await ray.pick { _ in column }
            XCTAssertEqual(ordinary?.y, 1)
            ray.includesFluids = true
            let selected = try await ray.pick { _ in column }
            XCTAssertEqual(selected?.y, 2)
        }
    }
    func testPasteGhostFollowsCursorBeforeAndAfterPlacingACopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        editing.trackPlacement(BlockRay(origin: SIMD3(8.5, 7, 5.5), direction: SIMD3(0, -1, 0)))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.presentedPreview?.proposal.extent.lower, .init(x: 8, y: 1, z: 5))
        XCTAssertEqual(editing.presentedPreview?.proposal.label, "Paste")
        XCTAssertNil(editing.overlay)
        editing.brushModel.applyImmediately = true
        editing.stamp(BlockRay(origin: SIMD3(8.5, 7, 5.5), direction: SIMD3(0, -1, 0)))
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        editing.trackPlacement(BlockRay(origin: SIMD3(9.5, 7, 5.5), direction: SIMD3(0, -1, 0)))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.presentedPreview?.proposal.extent.lower, .init(x: 9, y: 1, z: 5))
        XCTAssertTrue(editing.isStamping)
        editing.cancel()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.isStamping)
        XCTAssertTrue(editing.canPaintStructure)
        await fixture.session.shutdown()
    }

    func testBlockDragAndQuarterTurnCommitTogetherAndUndoRestoresNBT() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        let target = BlockPosition(x: 20, y: 1, z: 5)
        editing.choose(point, extending: false)
        editing.blockTransform.move(target, in: editing)
        await editing.blockTransform.waitUntilIdle()
        editing.blockTransform.rotate(1, in: editing)
        await editing.blockTransform.waitUntilIdle()
        XCTAssertEqual(editing.preview?.placement?.origin, target)
        XCTAssertNotNil(editing.preview?.placement?.source)
        editing.brushModel.applyImmediately = true
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        await Task.yield()
        await editing.waitForAction()
        let moved = try await editing.document.column(target.column)
        XCTAssertEqual(editing.blockTransform.turns, 0)
        XCTAssertEqual(moved?.blockEntities.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(editing.selection, BlockSelection(target, target))
        await editing.selectionModel.information.wait()
        XCTAssertEqual(editing.selectionModel.selectionState?.name, "minecraft:chest")
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.blockEntities.first?.data["CustomChest"], .long(99))
        await session.shutdown()
    }

    func testQuarterTurnUsesCardinalDirectionsAndFourTurnsRestoreSpatialStates() throws {
        let turn = BlockTransform(axis: .y, mirror: false)
        for (before, after) in [("north", "east"), ("east", "south"), ("south", "west"), ("west", "north"), ("up", "up"), ("down", "down")] {
            let state = BlockState(name: "minecraft:observer", properties: ["facing": before, "powered": "false"])
            XCTAssertEqual(try turn.state(state).properties["facing"], after)
            var restored = state
            for _ in 0..<4 { restored = try turn.state(restored) }
            XCTAssertEqual(restored, state)
        }
        for (before, after) in [("x", "z"), ("y", "y"), ("z", "x")] {
            XCTAssertEqual(try turn.state(BlockState(name: "minecraft:oak_log", properties: ["axis": before])).properties["axis"], after)
        }
        for rail in RailShape.allCases {
            let state = BlockState(name: "minecraft:rail", properties: ["shape": rail.rawValue, "waterlogged": "false"])
            var restored = state
            for _ in 0..<4 { restored = try turn.state(restored) }
            XCTAssertEqual(restored, state)
        }
        let stair = BlockState(name: "minecraft:oak_stairs", properties: ["facing": "north", "half": "top", "shape": "inner_left", "waterlogged": "true"])
        XCTAssertEqual(try turn.state(stair).properties, ["facing": "east", "half": "top", "shape": "inner_left", "waterlogged": "true"])
        let sign = BlockState(name: "minecraft:oak_sign", properties: ["rotation": "15", "waterlogged": "false"])
        XCTAssertEqual(try turn.state(sign).properties["rotation"], "3")
        XCTAssertEqual(MapColoring.allCases, [.material, .height, .slope, .relief])
    }

    func testDroppedItemPasteKeepsFractionalCursorPositionAndImmediateMoveHasOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let root = NBT.compound([
            "id": .string("minecraft:item"), "UUID": .ints([8, 7, 6, 5]),
            "Pos": .list(type: 6, [.double(2.13), .double(2), .double(3.79)]), "Rotation": .list(type: 5, [.float(82), .float(31)]),
            "Item": .compound(["id": .string("minecraft:egg"), "count": .int(3)]),
        ])
        let relative = try EntityTree.translated([root], by: SIMD3(-2, -2, -3))
        let clipboard = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: relative)
        let source = BlockPosition(x: 2, y: 2, z: 3)
        editing.submit(.edit(RegionEdit(selection: BlockSelection(source, source), pasting: clipboard, blocks: false)), immediately: true)
        await editing.waitForAction()
        let initialColumn = try await editing.document.column(source.column)
        let item = try XCTUnwrap(initialColumn?.entities.first { $0.id == "minecraft:item" })
        XCTAssertEqual(item.referenceIdentifier, "minecraft:egg")
        XCTAssertEqual(editing.exportMaterials?.guide?.entry(item.referenceIdentifier)?.wiki?.lastPathComponent, "Egg")
        editing.select(item)
        editing.brushModel.applyImmediately = true
        XCTAssertFalse(session.entityTransform.supportsPitch(in: session))
        var pose = try XCTUnwrap(session.entityTransform.pose(in: session))
        pose.position = SIMD3(3.123, 2.234, 4.567)
        pose.yaw = 113.5
        session.entityTransform.update(pose, in: session)
        session.entityTransform.finishGesture(in: session)
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.selectedEntity?.position, pose.position)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedEntity, item)
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        let ray = BlockRay(origin: SIMD3(8.173, 7, 5.829), direction: SIMD3(0, -1, 0))
        editing.trackPlacement(ray)
        await editing.placement.waitForTracking()
        let proposal = try XCTUnwrap(editing.placement.hint)
        XCTAssertFalse(proposal.showsBlockBounds)
        let edits = try proposal.validatedEdits()
        let hint = try XCTUnwrap(edits.first)
        let predicted = try EntityTree.translated(hint.clipboard?.entities ?? [], by: hint.selection.lower.vector)
        let predictedPoint = try EntityTree.position(try XCTUnwrap(predicted.first))
        for axis in 0..<3 { XCTAssertEqual(predictedPoint[axis], SIMD3(8.173, 1, 5.829)[axis], accuracy: 1e-12) }
        editing.stamp(ray)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let copies = try await editing.document.column(.init(x: 0, z: 0))?.entities.filter { $0.id == "minecraft:item" } ?? []
        XCTAssertEqual(copies.count, 2)
        let copy = try XCTUnwrap(copies.first { $0.data["UUID"] != item.data["UUID"] })
        for axis in 0..<3 { XCTAssertEqual(copy.position[axis], SIMD3(8.173, 1, 5.829)[axis], accuracy: 1e-12) }
        XCTAssertEqual(copy.data["Item"], item.data["Item"])
        XCTAssertNil(editing.preview)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(source.column)?.entities.filter { $0.id == "minecraft:item" }
        XCTAssertEqual(restored, [item])
        await session.shutdown()
    }

    func testPreviewSidesHaveOnlyTwoModesAndLabelTheViewingDirection() {
        XCTAssertEqual(SelectionViewMode.allCases, [.model, .sides])
        XCTAssertEqual(OrthographicProjection.allCases.map(\.viewLabel), ["Top Y-", "Bottom Y+", "North Z+", "South Z-", "East X-", "West X+"])
    }

}
