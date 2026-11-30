import AppKit
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

@MainActor final class CurrentPlacementTests: XCTestCase {
    func testPinnedQuarterTurnsKeepToInTheSceneAndOnTheKeyboardWhileAnEdgeCanMoveIt() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 8, 16))
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let stone = try BlockCatalog.resolve("stone")
        let copy = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [stone], indices: [0, 0, 0], objects: [])
        let to = BlockPosition(x: 10, y: 5, z: 10)
        let camera = CameraSnapshot(
            position: SIMD3(20, 15, -5), forward: simd_normalize(SIMD3<Float>(-10, -10, 15)), aspect: 1.6, inputAt: nil, orthographicSpan: 20)
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 1040, height: 650)
        viewport.layout()
        func paste() async {
            session.pasteClipboard()
            for axis in BlockAxis.allCases { editing.setPlacementCoordinate(axis, to: Double(to[axis])) }
            session.input.prefersLook = false
            session.input.active = true
            await editing.previewWork.wait()
            await editing.rotationWork.wait()
        }
        func sceneTurn(_ quarters: Int, pivot: SIMD3<Double>? = nil) async throws {
            viewport.updateGizmo(camera: camera)
            let gizmo = viewport.gizmo
            gizmo.selectAxis(.y, pivot: pivot)
            let turn = try XCTUnwrap(gizmo.quarterTurns.first { $0.quarters == quarters })
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: turn.point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                        pressure: 0))
            }
            gizmo.mouseDown(with: try mouse(.leftMouseDown))
            gizmo.mouseUp(with: try mouse(.leftMouseUp))
            await editing.waitForAction()
            await editing.previewWork.wait()
            await editing.rotationWork.wait()
        }
        let before = await editing.document.snapshot().stateDigest
        editing.retainClipboard(copy)
        await paste()
        let edge = to.vector + SIMD3(0, 0.5, 0)
        try await sceneTurn(1, pivot: edge)
        XCTAssertEqual(editing.preview?.placement?.origin, to + SIMD3(-1, 0, 0))
        try await sceneTurn(-1, pivot: edge)
        XCTAssertEqual(editing.preview?.placement?.origin, to)
        for quarters in [1, -1] {
            try await sceneTurn(quarters)
            XCTAssertEqual(editing.preview?.placement?.origin, to)
            XCTAssertEqual(editing.preview?.placement?.clipboard.size, SIMD3(1, 1, 3))
            let flags: NSEvent.ModifierFlags = quarters == 1 ? .shift : []
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                    characters: quarters == 1 ? "R" : "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: ViewportKey.rotate))
            viewport.keyDown(with: event)
            await editing.waitForAction()
            await editing.previewWork.wait()
            await editing.rotationWork.wait()
            XCTAssertEqual(editing.preview?.placement?.origin, to)
            XCTAssertEqual(editing.preview?.placement?.clipboard.size, copy.size)
        }
        try await sceneTurn(1)
        XCTAssertFalse(EditorCommand.undo.enabled(in: session))
        XCTAssertEqual(editing.statusModel.message, "Transform preview · Apply or Cancel")
        editing.apply()
        await editing.waitForAction()
        let accepted = await editing.document.history()
        XCTAssertEqual(accepted.entries.count, 1)
        let pasted = try await editing.document.readSelection(BlockSelection(to, to + SIMD3(0, 0, 2)))
        XCTAssertEqual((0..<3).map { pasted.state(.init(x: 0, y: 0, z: $0)) }, [stone, stone, stone])
        editing.undo()
        await editing.waitForAction()
        let restored = await editing.document.snapshot().stateDigest
        XCTAssertEqual(restored, before)

        await session.shutdown()
    }

    func testMirrorUsesOnlyEnabledPasteContentsAndRechecksBlocksWhenEnabledAgain() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        let sign = try BlockCatalog.resolve("oak_sign[rotation=0]")
        let pig = try EntityCreation(identifier: "minecraft:pig").build(at: SIMD3(0.25, 0.25, 0.5), dataVersion: 3955)
        editing.retainClipboard(
            BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [sign], indices: [0], objects: [], entities: [pig]))
        session.pasteClipboard()
        let to = BlockPosition(x: 12, y: 2, z: 3)
        for axis in BlockAxis.allCases { editing.setPlacementCoordinate(axis, to: Double(to[axis])) }
        var options = editing.pasteOptionsInput(for: .placement)
        options.blocks = false
        try editing.preparePasteOptions(options, target: editing.pasteOptionsTarget(for: .placement))
        await editing.waitForAction()
        editing.mirrorAxis = .y
        editing.transform(mirror: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let mirrored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(mirrored.origin, to)
        XCTAssertFalse(mirrored.blocks)
        XCTAssertNil(mirrored.clipboard.state(.zero))
        let mirroredPig = try XCTUnwrap(mirrored.clipboard.entities?.first)
        XCTAssertEqual(try EntityTree.position(mirroredPig), SIMD3(0.25, 0.75, 0.5))
        XCTAssertEqual(editing.pasteOptionsClipboard(for: .placement)?.state(.zero), sign)
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))

        options = editing.pasteOptionsInput(for: .placement)
        options.blocks = true
        try editing.preparePasteOptions(options, target: editing.pasteOptionsTarget(for: .placement))
        await editing.waitForAction()
        XCTAssertTrue(editing.statusModel.actionError?.contains("No supported orientation for minecraft:oak_sign") == true, editing.statusModel.message)
        XCTAssertEqual(editing.preview?.placement?.contentID, mirrored.contentID)
        XCTAssertTrue(EditorCommand.apply.enabled(in: session))
        editing.apply()
        await editing.waitForAction()
        let destination = try await editing.document.readSelection(BlockSelection(to, to))
        XCTAssertEqual(destination.state(.zero), .air)
        XCTAssertEqual(destination.entities?.compactMap { $0["id"]?.text }, ["minecraft:pig"])
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(to, to))
        XCTAssertTrue(undone.entities?.isEmpty != false)
        await session.shutdown()
    }

    func testTransformPreviewKeepsPriorPaintInHistoryUntilOneApplyAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        let first = BlockPosition(x: 5, y: 0, z: 5)
        let second = first + SIMD3(1, 0, 0)
        let glass = try BlockCatalog.resolve("glass")
        editing.setApplyImmediately(true)
        editing.acceptProposal(.edit(RegionEdit(selection: BlockSelection(first, first), state: glass), label: "Paint", brush: true))
        await editing.waitForAction()
        let paint = await editing.document.snapshot().stateDigest
        editing.setApplyImmediately(false)
        editing.select(BlockSelection(first, second))
        editing.blockTransform.mirror(around: .x, in: editing)
        editing.blockTransform.finish(in: editing)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.statusModel.message, "Transform preview · Apply or Cancel")
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label), ["Paint"])
        XCTAssertTrue(EditorCommand.undo.enabled(in: session))
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.map(\.label), ["Paint", "Mirror"])
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone, paint)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 1)
        await session.shutdown()
    }

    func testMirrorDefaultsToHorizontalAndKeepsTheRotationAxisIndependent() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bed = BlockState(name: "minecraft:yellow_bed", properties: ["facing": "west", "part": "foot", "occupied": "false"])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [bed, stone], indices: [0, 1], objects: [])
        let target = BlockPosition(x: 12, y: 1, z: 3)
        let bytes = try Data(contentsOf: fixture.file)
        editing.retainClipboard(value)
        editing.paste(followCursor: false)
        editing.movePreview(to: target)
        XCTAssertEqual(editing.transformAxis, .y)
        XCTAssertEqual(editing.mirrorAxis, .x)
        editing.transform(mirror: true)
        await editing.waitForAction()
        let mirrored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(mirrored.origin, target)
        XCTAssertEqual(mirrored.clipboard.state(.zero), stone)
        XCTAssertEqual(mirrored.clipboard.state(.init(x: 1, y: 0, z: 0))?.properties["facing"], "east")
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(editing.transformAxis, .y)
        editing.transform(mirror: true)
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.clipboard.state(.zero), bed)
        XCTAssertEqual(editing.preview?.placement?.clipboard.state(.init(x: 1, y: 0, z: 0)), stone)
        editing.mirrorAxis = .y
        await editing.rotationWork.wait()
        XCTAssertTrue(editing.rotationAxes.contains(.y))
        editing.transform(mirror: false)
        await editing.waitForAction()
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size, SIMD3(1, 1, 2))
        XCTAssertEqual(editing.preview?.placement?.origin, target)
        XCTAssertEqual(editing.mirrorAxis, .y)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testRejectedMirrorShowsTheReasonKeepsThePreviewAndAllowsCancelOrCorrection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let sign = BlockState(name: "minecraft:oak_sign", properties: ["rotation": "0", "waterlogged": "false"])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [sign], indices: [0], objects: [])
        let target = BlockPosition(x: 12, y: 1, z: 3)
        let bytes = try Data(contentsOf: fixture.file)
        editing.retainClipboard(value)
        editing.paste(followCursor: false)
        editing.movePreview(to: target)
        for cancel in [true, false] {
            editing.mirrorAxis = .y
            editing.transform(mirror: true)
            await editing.waitForAction()
            await editing.previewWork.wait()
            let reason = try XCTUnwrap(editing.statusModel.actionError)
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertTrue(reason.hasPrefix("Mirror:"), reason)
            XCTAssertTrue(session.issues.issues.contains { $0.text.contains(reason) })
            XCTAssertEqual(plan.clipboard.state(.zero), sign)
            XCTAssertEqual(plan.origin, target)
            XCTAssertFalse(EditorCommand.apply.enabled(in: session))
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            if cancel {
                editing.cancel()
                XCTAssertNil(editing.statusModel.actionError)
                XCTAssertNil(editing.preview)
                editing.paste(followCursor: false)
                editing.movePreview(to: target)
            }
        }
        editing.mirrorAxis = .x
        editing.transform(mirror: true)
        XCTAssertNil(editing.statusModel.actionError)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.statusModel.actionError)
        editing.apply()
        await editing.waitForAction()
        let placed = try await editing.document.readSelection(BlockSelection(target, target))
        XCTAssertEqual(placed.state(.zero)?.name, sign.name)
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(BlockSelection(target, target))
        XCTAssertEqual(restored.state(.zero), fixture.value.state(target))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testCursorFollowingTransformsKeepTheWorldAnchorAndReturnAfterAFullCycle() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 16, 32))
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = BlockSelection(.zero, .init(x: 7, y: 6, z: 10))
        let value = try await editing.document.readSelection(source)
        editing.retainClipboard(value)
        editing.clipboardAnchor = .init(x: 2, y: 1, z: 3)
        editing.paste(followCursor: true)
        editing.movePreview(to: .init(x: -18, y: 2, z: -20))
        let initial = try XCTUnwrap(editing.preview?.placement)
        let anchor = editing.placementAnchor
        let fixed = initial.origin + anchor
        editing.transformAxis = .y
        for _ in 0..<4 {
            editing.transform(mirror: false)
            await editing.waitForAction()
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertEqual(plan.origin + editing.placementAnchor, fixed)
            XCTAssertTrue(editing.placement.followsCursor)
            XCTAssertEqual(plan.source, initial.source)
        }
        for _ in 0..<2 {
            editing.transform(mirror: true)
            await editing.waitForAction()
            let plan = try XCTUnwrap(editing.preview?.placement)
            XCTAssertEqual(plan.origin + editing.placementAnchor, fixed)
            XCTAssertTrue(editing.placement.followsCursor)
        }
        let restored = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(restored.origin, initial.origin)
        XCTAssertEqual(restored.clipboard.indices, value.indices)
        XCTAssertEqual(restored.clipboard.objects, value.objects)
        XCTAssertEqual(editing.placementAnchor, anchor)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        await editing.previewWork.wait()
        editing.placement.freezePlacement()
        editing.apply()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.history()
        XCTAssertEqual(undone.cursor, 0)
        await fixture.session.shutdown()
    }

    func testRotatingPastedClipboardKeepsItsContentsAndNeverRemovesTheOldSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let target = BlockPosition(x: 9, y: 1, z: 5)
        editing.choose(source, extending: false)
        let clipboard = try await editing.document.readSelection(BlockSelection(source, source))
        editing.retainClipboard(clipboard)
        editing.paste()
        XCTAssertTrue(editing.placement.followsCursor)
        editing.movePreview(to: target)
        editing.blockTransform.rotate(1, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let plan = try XCTUnwrap(editing.preview?.placement)
        XCTAssertNil(plan.source)
        XCTAssertEqual(plan.origin, target)
        XCTAssertEqual(plan.clipboard.objects.first?.data["CustomChest"], .long(99))
        editing.brushModel.applyImmediately = false
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        let before = await editing.document.history()
        XCTAssertEqual(before.entries.count, 0)
        editing.apply()
        await editing.waitForAction()
        let column = try await editing.document.column(source.column)
        XCTAssertEqual(column?.blockEntities.count, 2)
        XCTAssertEqual(editing.selection, BlockSelection(target, target))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(source.column)
        XCTAssertEqual(restored?.blockEntities.count, 1)
        XCTAssertEqual(editing.selection, BlockSelection(source, source))
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection, BlockSelection(target, target))
        await session.shutdown()
    }

    func testPasteClickWaitsForItsCursorTargetAndHasOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.clear()
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: []))
        editing.paste()
        XCTAssertNotNil(editing.preview)
        editing.brushModel.applyImmediately = true
        let ray = BlockRay(origin: SIMD3(10.375, 12, 6.625), direction: SIMD3(0, -1, 0))
        editing.confirmPlacement(ray)
        await editing.placement.waitForTracking()
        for _ in 0..<10 { await Task.yield() }
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        XCTAssertEqual(column?.sections[0]?.state(10, 1, 6), stone)
        XCTAssertEqual(editing.selection?.lower, BlockPosition(x: 10, y: 1, z: 6))
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        await session.shutdown()
    }

    func testFixedPasteCoordinatesRejectPaintingAndConfirmTheDisplayedTargetWithOneUndo() async throws {
        for immediate in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let bytes = try Data(contentsOf: fixture.file)
            let target = BlockPosition(x: 9, y: 2, z: 2)
            let glass = BlockState(name: "minecraft:glass", properties: [:])
            editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: []))
            editing.setApplyImmediately(immediate)
            session.pasteClipboard()
            editing.setPlacementCoordinate(.x, to: Double(target.x))
            editing.setPlacementCoordinate(.y, to: Double(target.y))
            editing.setPlacementCoordinate(.z, to: Double(target.z))
            XCTAssertNotNil(editing.paintClipboard)
            XCTAssertFalse(editing.placement.followsCursor)
            XCTAssertEqual(editing.preview?.placement?.origin, target)
            let ray = fixture.ray(14.5)
            XCTAssertFalse(editing.beginStructureStroke(ray))
            editing.confirmPlacement(ray)
            await editing.placement.waitForTracking()
            await editing.waitForAction()
            if !immediate {
                XCTAssertEqual(editing.preview?.placement?.origin, target)
                let unchanged = await editing.document.history()
                XCTAssertTrue(unchanged.entries.isEmpty)
                editing.apply()
                await editing.waitForAction()
            }
            let column = try await editing.document.column(.init(x: 0, z: 0))
            let history = await editing.document.history()
            XCTAssertEqual(column?.sections[0]?.state(9, 2, 2), glass)
            XCTAssertEqual(column?.sections[0]?.state(14, 1, 2), .air)
            XCTAssertEqual(history.entries.count, 1)
            let applied = try XCTUnwrap(editing.statusModel.history.entries.last { editing.editHistory.worldCommand($0) != nil })
            editing.cancel()
            editing.restoreHistory(to: applied.index - 1)
            await editing.waitForAction()
            let undone = try await editing.document.column(.init(x: 0, z: 0))
            XCTAssertEqual(undone?.sections[0]?.state(9, 2, 2), .air)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
        }
    }

    func testManyBlockMotionsOnlyPreviewUntilReleaseAndCommitTheLastTargetOnce() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let target = BlockPosition(x: 12, y: 3, z: 6)
        editing.choose(source, extending: false)
        editing.brushModel.applyImmediately = true
        for i in 0..<100 { editing.blockTransform.move(BlockPosition(x: 6 + i % 6, y: 2, z: 6), in: editing) }
        editing.blockTransform.move(target, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let before = await editing.document.history()
        XCTAssertEqual(before.entries.count, 0)
        editing.blockTransform.finish(in: editing)
        await editing.blockTransform.waitUntilIdle()
        await editing.waitForAction()
        let after = await editing.document.history()
        XCTAssertEqual(after.entries.count, 1)
        XCTAssertEqual(editing.selection?.lower, target)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower, source)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selection?.lower, target)
        await session.shutdown()
    }

    func testConsecutiveMovesAndHistoryBranchRestoreTheSelectionAndGizmoWithTheWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let first = BlockPosition(x: 9, y: 2, z: 5)
        let second = BlockPosition(x: 12, y: 3, z: 6)
        let branch = BlockPosition(x: 7, y: 1, z: 3)
        editing.choose(source, extending: false)
        editing.selectedCells = [source]
        editing.selectionModel.thickness = 2
        let original = editing.selectionModel.snapshot
        editing.setApplyImmediately(true)
        let baseline = editing.statusModel.history.cursor
        func move(to point: BlockPosition) async {
            editing.blockTransform.move(point, in: editing)
            await editing.blockTransform.waitUntilIdle()
            editing.blockTransform.finish(in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.waitForAction()
        }
        func verify(at point: BlockPosition) async throws {
            XCTAssertEqual(editing.selection, BlockSelection(point, point))
            let column = try await editing.document.column(point.column)
            XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15).name, "minecraft:chest")
            let view = PlacementGizmo(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            let parent = NSView(frame: view.frame)
            parent.addSubview(view)
            let center = point.vector + SIMD3(repeating: 0.5)
            let camera = CameraSnapshot(position: center + SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 4 / 3, inputAt: nil)
            view.update(camera: camera, selection: editing.selection)
            XCTAssertEqual(view.projection?.center, center)
            XCTAssertNotEqual(view.handles.first?.start, view.projection?.project(point.vector))
            XCTAssertEqual(view.handles.count, 3)
            withExtendedLifetime(parent) {
                for handle in view.handles {
                    XCTAssertGreaterThan(hypot(handle.end.x - handle.start.x, handle.end.y - handle.start.y), 20)
                    let midpoint = CGPoint(x: (handle.start.x + handle.end.x) / 2, y: (handle.start.y + handle.end.y) / 2)
                    XCTAssertTrue(view.hitTest(midpoint) === view)
                }
            }
        }
        await move(to: first)
        await move(to: second)
        let accepted = editing.statusModel.history.cursor
        try await verify(at: second)
        editing.undo()
        await editing.waitForAction()
        try await verify(at: first)
        editing.undo()
        await editing.waitForAction()
        try await verify(at: source)
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        editing.restoreHistory(to: accepted)
        await editing.waitForAction()
        try await verify(at: second)
        editing.restoreHistory(to: baseline)
        await editing.waitForAction()
        try await verify(at: source)
        await move(to: branch)
        try await verify(at: branch)
        XCTAssertFalse(editing.editHistory.canRedo)
        editing.undo()
        await editing.waitForAction()
        try await verify(at: source)
        editing.redo()
        await editing.waitForAction()
        try await verify(at: branch)
        await fixture.session.shutdown()
    }
}
