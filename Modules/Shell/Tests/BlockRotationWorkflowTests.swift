import AppKit
import Editing
import Formats
import MapsCore
import Meshing
import Metal
import Rendering
import SwiftUI
import Voxel
import WorldModel
import XCTest
import simd

@testable import Document
@testable import Shell
@testable import WorldModel

@MainActor final class BlockRotationWorkflowTests: XCTestCase {
    func testPendingMoveShowsItsSourceUntilCancelOrApplyAndPasteHasNoSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let source = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 7, y: 3, z: 7))
        let destination = BlockPosition(x: 9, y: 10, z: 1)
        editing.select(source)
        editing.setApplyImmediately(false)
        session.input.active = true
        session.input.prefersLook = false
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        let gizmo = try XCTUnwrap(viewport.subviews.first { $0 is PlacementGizmo } as? PlacementGizmo)
        let camera = CameraSnapshot(position: SIMD3(20, 20, -24), forward: simd_normalize(SIMD3<Float>(-12, -16, 28)), aspect: 4 / 3, inputAt: nil)
        for apply in [false, true] {
            editing.blockTransform.move(destination, in: editing)
            editing.blockTransform.finish(in: editing)
            await editing.blockTransform.waitUntilIdle()
            await editing.previewWork.wait()
            let placed = try XCTUnwrap(editing.presentedPreview?.proposal.placement)
            XCTAssertEqual(placed.source?.selection, source)
            XCTAssertEqual(placed.origin, destination)
            viewport.updateGizmo(camera: camera)
            XCTAssertEqual(gizmo.moveSource, OutlineBox(source))
            XCTAssertEqual(gizmo.bodyBox, OutlineBox(placed.selection))
            let plain = PlacementGizmo(frame: gizmo.frame)
            plain.update(
                camera: camera, selection: placed.selection, pivot: editing.presentedPreview?.pivot, rotationAxes: editing.rotationAxes,
                controlBounds: session.sceneControlBounds(viewport.bounds), edgePivotPicking: true)
            for x in stride(from: 0, to: 800, by: 20) {
                for y in stride(from: 0, to: 600, by: 20) {
                    let point = CGPoint(x: x, y: y)
                    if (gizmo.quarterTurns + plain.quarterTurns).contains(where: { $0.rect.contains(point) }) { continue }
                    XCTAssertEqual(gizmo.hitTest(point) != nil, plain.hitTest(point) != nil)
                }
            }
            XCTAssertFalse(editing.statusModel.isDirty)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let bitmap = try XCTUnwrap(gizmo.bitmapImageRepForCachingDisplay(in: gizmo.bounds))
                gizmo.cacheDisplay(in: gizmo.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("pending-move-source.png"))
            }
            if apply { editing.apply() } else { editing.cancel() }
            await editing.waitForAction()
            await editing.previewWork.wait()
            viewport.updateGizmo(camera: camera)
            XCTAssertNil(gizmo.moveSource)
            if apply {
                XCTAssertTrue(editing.statusModel.canUndo)
                editing.undo()
                await editing.waitForAction()
                editing.select(source)
            }
        }
        editing.copy()
        await editing.waitForAction()
        editing.paste()
        await editing.previewWork.wait()
        viewport.updateGizmo(camera: camera)
        XCTAssertNotNil(editing.presentedPreview)
        XCTAssertNil(gizmo.moveSource)
        editing.cancel()
        await session.shutdown()
    }

    func testPortalFramesKeepAllRotationAxesAndChangingTheSelectionRejectsOldCapabilities() async throws {
        let scenario = try BlockRingScenario()
        defer { scenario.fixture.remove() }
        let catalog = try BlockCatalog.shared.get()
        try await scenario.open(state: catalog.state("minecraft:end_portal_frame"))
        await scenario.verifyRotationAxes(Set(BlockAxis.allCases))
        let editing = scenario.editing!
        let log = BlockPosition(x: 6, y: 1, z: 4)
        let change = try await editing.document.fill(BlockSelection(log, log), with: catalog.state("minecraft:oak_log"), id: UUID())
        await editing.changed(change)
        await editing.refreshStatus()
        editing.choose(scenario.point, extending: false)
        editing.choose(log, extending: false)
        await scenario.verifyRotationAxes(Set(BlockAxis.allCases))
        editing.choose(scenario.point, extending: false)
        await scenario.verifyRotationAxes(Set(BlockAxis.allCases))
        editing.updateRotationAxes()
        XCTAssertTrue(editing.rotationWork.running)
        editing.pauseBackgroundWork()
        XCTAssertFalse(editing.rotationWork.running)
        editing.clear()
        await editing.rotationWork.wait()
        XCTAssertTrue(editing.rotationAxes.isEmpty)
        await scenario.fixture.session.shutdown()
    }

    func testLogRotationWithTheWorkspaceMountedKeepsPreviewApplyAndUndoAlive() async throws {
        let scenario = try BlockRingScenario()
        defer { scenario.fixture.remove() }
        let original = BlockState(name: "minecraft:oak_log", properties: ["axis": "y"])
        let rotated = BlockState(name: "minecraft:oak_log", properties: ["axis": "z"])
        try await scenario.open(state: original)
        let session = scenario.fixture.session
        let editing = try XCTUnwrap(session.editing)
        let host = NSHostingView(rootView: WorkspaceView(session: session))
        host.frame = CGRect(x: 0, y: 0, width: 1040, height: 640)
        func hasMountedViewport(_ view: NSView) -> Bool {
            if let viewport = view as? MetalViewport { return viewport.session === session && !viewport.bounds.isEmpty }
            return view.subviews.contains { hasMountedViewport($0) }
        }
        await waitForLayout(host, when: { hasMountedViewport(host) })
        for immediate in [false, true] {
            let initialCursor = editing.statusModel.history.cursor
            editing.setApplyImmediately(immediate)
            try await scenario.dragRing(.x)
            await editing.waitForAction()
            if !immediate {
                await waitForLayout(host)
                XCTAssertEqual(editing.preview?.label, "Rotate")
                try await scenario.verifyPreview(expected: rotated)
                XCTAssertEqual(editing.statusModel.history.cursor, initialCursor)
                XCTAssertTrue(EditorCommand.apply.enabled(in: session))
                EditorCommand.apply.perform(in: session)
                await editing.waitForAction()
                await editing.previewWork.wait()
            }
            await waitForLayout(host)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(editing.statusModel.history.cursor, initialCursor + 1)
            XCTAssertEqual(editing.statusModel.history.entries.last { editing.editHistory.worldCommand($0) != nil }?.label, "Rotate")
            try await scenario.verifyState(rotated)
            XCTAssertTrue(EditorCommand.undo.enabled(in: session))
            EditorCommand.undo.perform(in: session)
            await editing.waitForAction()
            await editing.previewWork.wait()
            await waitForLayout(host)
            XCTAssertNil(editing.preview)
            XCTAssertEqual(editing.statusModel.history.cursor, initialCursor)
            try await scenario.verifyState(original)
        }
        await session.shutdown()
    }

    func testRotatedPreviewFollowsCursorCanBeDraggedByItsBodyAndKeepsOneUndo() async throws {
        let scenario = try BlockRingScenario()
        defer { scenario.fixture.remove() }
        let original = BlockState(name: "minecraft:birch_log", properties: ["axis": "y"])
        try await scenario.open(state: original)
        try await scenario.dragRing(.x)
        try await scenario.follow(to: .init(x: 12, y: 1, z: 2))
        try scenario.verifyGizmoFollowsPreview()
        try await scenario.dragBody(to: .init(x: 14, y: 1, z: 2))
        try scenario.verifyGizmoFollowsPreview()
        try await scenario.dragRing(.y)
        XCTAssertEqual(scenario.editing.preview?.placement?.origin, .init(x: 14, y: 1, z: 2))
        XCTAssertEqual(scenario.editing.preview?.label, "Move and rotate")
        await scenario.apply()
        try await scenario.verifyState(.air)
        try await scenario.verifyState(.init(name: "minecraft:birch_log", properties: ["axis": "x"]), at: .init(x: 14, y: 1, z: 2))
        await scenario.undoAndCancelPreview()
        try await scenario.verifyState(original)
        try await scenario.verifyState(.air, at: .init(x: 14, y: 1, z: 2))
        await scenario.fixture.session.shutdown()
    }

    func testLargeRingRotationHasBoundedPreviewPreservesNBTAndSurvivesUndoSaveAndReopen() async throws {
        let scenario = try BlockRingScenario(size: SIMD3(96, 24, 96))
        defer { scenario.fixture.remove() }
        let selection = BlockSelection(.zero, .init(x: 95, y: 23, z: 95))
        try await scenario.open(state: .init(name: "minecraft:birch_log", properties: ["axis": "x"]), selection: selection)
        try await scenario.captureOriginal()
        try await scenario.dragRing(.y)
        try await scenario.verifyLargePreview()
        await scenario.cancel()
        try await scenario.verifyOriginal()
        try await scenario.dragRing(.y)
        await scenario.apply()
        try await scenario.verifyLargeRotation()
        await scenario.undoAndCancelPreview()
        try await scenario.verifyOriginal()
        try await scenario.dragRing(.y)
        await scenario.apply()
        try await scenario.saveAndVerifyReopenedRotation()
        await scenario.fixture.session.shutdown()
    }

    func testImmediateRingRotationAndFourQuarterTurnsDoNotLoseBlocksOrCreateExtraUndoSteps() async throws {
        let scenario = try BlockRingScenario()
        defer { scenario.fixture.remove() }
        let original = BlockState(name: "minecraft:birch_log", properties: ["axis": "y"])
        try await scenario.open(state: original, immediately: true)
        try await scenario.dragRing(.x)
        await scenario.editing.waitForAction()
        XCTAssertNil(scenario.editing.preview)
        try await scenario.verifyState(.init(name: "minecraft:birch_log", properties: ["axis": "z"]))
        await scenario.undoAndCancelPreview()
        try await scenario.verifyState(original)
        scenario.editing.setApplyImmediately(false)
        let before = await scenario.editing.document.history()
        for _ in 0..<4 { try await scenario.dragRing(.x) }
        XCTAssertTrue(scenario.editing.blockTransform.isUnchanged)
        scenario.editing.apply()
        XCTAssertNil(scenario.editing.preview)
        let after = await scenario.editing.document.history()
        XCTAssertEqual(after, before)
        try await scenario.verifyState(original)
        await scenario.fixture.session.shutdown()
    }

    func testWarmTerrainFlightsAndMapsWhileEditingAndUndoingKeepTheLatestSnapshot() async throws {
        let scenario = try WarmMapFlightScenario()
        defer { scenario.remove() }
        try await scenario.prepare()
        try await scenario.flyWhileEditing()
        try await scenario.verifyRestoredWorldAndMap()
        await scenario.finish()
    }

    func testSingleBlockRingPreviewCancelApplyAndUndoKeepTheBlockVisible() async throws {
        let cases: [(BlockState, BlockAxis, BlockState)] = [
            (.init(name: "minecraft:grass_block", properties: ["snowy": "false"]), .y, .init(name: "minecraft:grass_block", properties: ["snowy": "false"])),
            (.init(name: "minecraft:birch_log", properties: ["axis": "y"]), .y, .init(name: "minecraft:birch_log", properties: ["axis": "y"])),
            (.init(name: "minecraft:birch_log", properties: ["axis": "y"]), .x, .init(name: "minecraft:birch_log", properties: ["axis": "z"])),
        ]
        for (state, axis, expected) in cases {
            let scenario = try BlockRingScenario()
            defer { scenario.fixture.remove() }
            try await scenario.open(state: state)
            try await scenario.dragRing(axis)
            try await scenario.verifyPreview(expected: expected)
            await scenario.cancel()
            try await scenario.verifyState(state)
            try await scenario.dragRing(axis)
            await scenario.apply()
            try await scenario.verifyState(expected)
            if expected != state {
                await scenario.undoAndCancelPreview()
                try await scenario.verifyState(state)
            }
            await scenario.fixture.session.shutdown()
        }
    }

    func testMapEntitySelectionKeepsBlockHoverFeedbackAndTheSelectedTarget() async throws {
        for id in ["minecraft:cow", "minecraft:chest_minecart"] { try await verifyMapSelectionAndHover(id) }
    }

    private func verifyMapSelectionAndHover(_ id: String) async throws {
        let fixture = try EditorFeedbackFixture(entityID: id)
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.input.active = true
        session.input.prefersLook = false
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, try XCTUnwrap(fixture.value.entities))).first)
        session.selectMapEntity(MapEntity(name: ObjectNames.label(entity), position: try EntityTree.block(entity.data), entity: entity))
        await editing.waitForAction()
        await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity, entity)
        let selected = editing.selectionRequest
        session.hover(fixture.ray(8.5))
        await session.inspection.waitUntilIdle()
        XCTAssertEqual(session.inspection.name, "Stone")
        let viewport = MetalViewport(session: session)
        let texture = try SceneCapture.texture(in: session)
        let camera = CameraSnapshot(position: SIMD3(6, 5, -3), forward: simd_normalize(SIMD3<Float>(0, -3, 8)), aspect: 1.6, inputAt: nil)
        let frame = viewport.sceneFrame(texture: texture, camera: camera)
        XCTAssertEqual(frame.hover, OutlineBox(lower: SIMD3(8, 0, 2), upper: SIMD3(9, 1, 3)))
        XCTAssertEqual(editing.selectionRequest, selected)
        XCTAssertEqual(session.entityTransform.pose(in: session)?.position, entity.position)
        XCTAssertTrue(frame.auras.contains { $0.selected })
        session.clearHover()
        XCTAssertNil(viewport.sceneFrame(texture: texture, camera: camera).hover)
        XCTAssertEqual(editing.selectionRequest, selected)
        await session.shutdown()
    }
}

@MainActor private final class BlockRingScenario {
    let fixture: EditorFeedbackFixture
    let point = BlockPosition(x: 4, y: 1, z: 4)
    private(set) var editing: EditingSession!
    private var viewport: MetalViewport!
    private var ringView: PlacementGizmo!
    private var texture: (any MTLTexture)!
    private var camera: CameraSnapshot!
    private var original: BlockState!
    private var before: [UInt8] = []
    private var captured: CapturedSelection?

    init(size: SIMD3<Int> = SIMD3(32, 8, 8)) throws { fixture = try EditorFeedbackFixture(size: size) }

    func open(state: BlockState, selection: BlockSelection? = nil, immediately: Bool = false) async throws {
        await fixture.open()
        let session = fixture.session
        editing = try XCTUnwrap(session.editing)
        let change = try await editing.document.fill(BlockSelection(point, point), with: state, id: UUID())
        await editing.changed(change)
        await editing.refreshStatus()
        original = state
        editing.choose(point, extending: false)
        if let selection { editing.select(selection) }
        editing.setApplyImmediately(immediately)
        session.input.active = true
        session.input.prefersLook = false
        viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        viewport.layout()
        ringView = try XCTUnwrap(viewport.subviews.first { $0 is PlacementGizmo } as? PlacementGizmo)
        let center = selection.map { ($0.lower.vector + $0.upper.vector) / 2 + SIMD3(repeating: 0.5) } ?? point.vector + SIMD3(repeating: 0.5)
        let distance = selection.map { Double(max($0.dimensions.x, $0.dimensions.y, $0.dimensions.z)) / 8 } ?? 1
        camera = CameraSnapshot(position: center + SIMD3(5, 7, -8) * distance, forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 1.6, inputAt: nil)
        texture = try SceneCapture.texture(in: session)
        await session.coordinator?.finish()
        before = try await SceneCapture.pixels(viewport.sceneFrame(texture: texture, camera: camera), in: session)
    }

    func dragRing(_ axis: BlockAxis) async throws {
        await editing.rotationWork.wait()
        viewport.updateGizmo(camera: camera)
        ringView.selectAxis(axis)
        let turn = try XCTUnwrap(ringView.quarterTurns.first { $0.axis == axis && $0.quarters == 1 })
        ringView.mouseDown(with: try event(.leftMouseDown, turn.point))
        XCTAssertTrue(ringView.isDragging)
        ringView.mouseUp(with: try event(.leftMouseUp, turn.point))
        await editing.blockTransform.waitUntilIdle()
        await editing.previewWork.wait()
    }

    func verifyRotationAxes(_ expected: Set<BlockAxis>) async {
        await editing.rotationWork.wait()
        XCTAssertEqual(editing.rotationAxes, expected)
        viewport.updateGizmo(camera: camera)
        XCTAssertEqual(Set((ringView.projection?.rings ?? []).map(\.axis)), Set(expected.map(\.index)))
    }

    func follow(to point: BlockPosition) async throws {
        editing.placement.followsCursor = true
        editing.trackPlacement(ray(at: point))
        await editing.placement.waitForTracking()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, point)
    }

    func dragBody(to point: BlockPosition) async throws {
        let origin = try XCTUnwrap(editing.preview?.placement).selection.lower
        let drag = fixture.session.entityDrag
        drag.begin(ray(at: origin), editing: editing, session: fixture.session)
        drag.move(ray(at: point))
        drag.release(ray(at: point))
        await drag.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.origin, point)
        XCTAssertFalse(editing.placement.followsCursor)
    }

    func verifyGizmoFollowsPreview() throws {
        let selection = try XCTUnwrap(editing.preview?.placement).selection
        let center = (selection.lower.vector + selection.upper.vector + 1) / 2
        camera = CameraSnapshot(position: center + SIMD3(5, 7, -8), forward: simd_normalize(SIMD3<Float>(-5, -7, 8)), aspect: 1.6, inputAt: nil)
        viewport.updateGizmo(camera: camera)
        let projection = try XCTUnwrap(ringView.projection)
        XCTAssertEqual(projection.center, center)
        let fractions = [0.15, 0.35, 0.65, 0.85]
        let bodyPoints = fractions.flatMap { x in
            fractions.flatMap { y in
                fractions.compactMap { z in
                    projection.project(selection.lower.vector + SIMD3<Double>(selection.dimensions) * SIMD3(x, y, z))
                }
            }
        }
        XCTAssertTrue(bodyPoints.contains { ringView.hitTest($0) == nil }, "The body outside the axis handles must remain available for free dragging")
        for turn in ringView.quarterTurns { XCTAssertTrue(ringView.hitTest(turn.point) === ringView) }
        for handle in ringView.handles { XCTAssertTrue(ringView.hitTest(handle.end) === ringView) }
    }

    private func ray(at point: BlockPosition) -> BlockRay {
        BlockRay(origin: point.vector + SIMD3(0.5, 4, 0.5), direction: SIMD3(0, -1, 0))
    }

    func verifyPreview(expected: BlockState) async throws {
        XCTAssertNotNil(editing.preview)
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit)
        XCTAssertEqual(prepared.command.changedBlocks, expected == original ? 0 : 1)
        if expected == original {
            XCTAssertTrue(editing.previewDetail.hasPrefix("No blocks would change"), editing.previewDetail)
            XCTAssertFalse(editing.canApplyPreview)
        } else {
            XCTAssertTrue(editing.previewDetail.hasPrefix("Rotate · 1 block"), editing.previewDetail)
            XCTAssertTrue(editing.canApplyPreview)
        }
        try await verifyState(original)
        let shown = try await SceneCapture.pixels(viewport.sceneFrame(texture: texture, camera: camera), in: fixture.session)
        XCTAssertGreaterThan(Set(shown).count, 4)
        if expected == original {
            let index = (texture.width / 2 + texture.height / 2 * texture.width) * 4
            XCTAssertEqual(Array(shown[index..<index + 4]), Array(before[index..<index + 4]), "An unchanged rotation must keep the visible block at the center")
        }
    }

    func cancel() async {
        editing.cancel()
        await editing.previewWork.wait()
    }
    func apply() async {
        XCTAssertTrue(
            editing.canApplyPreview || editing.previewFailure?.hasPrefix("No blocks would change") == true,
            editing.statusModel.message + " · " + editing.previewDetail + " · " + (editing.previewFailure ?? ""))
        editing.apply()
        await editing.waitForAction()
        await editing.previewWork.wait()
    }
    func undoAndCancelPreview() async {
        guard
            let entry = editing.statusModel.history.entries.last(where: {
                $0.index <= editing.statusModel.history.cursor && editing.editHistory.worldCommand($0) != nil
            })
        else {
            return XCTFail("No content action to undo")
        }
        editing.restoreHistory(to: entry.index - 1)
        await editing.waitForAction()
        if editing.preview != nil { editing.cancel() }
        await editing.previewWork.wait()
    }

    func captureOriginal() async throws {
        captured = try await editing.document.readSelection(try XCTUnwrap(editing.selectionRequest))
    }

    func verifyOriginal() async throws {
        let source = try XCTUnwrap(captured)
        let actual = try await editing.document.readSelection(SelectionRequest(selection: source.value.selection(at: .zero)))
        XCTAssertEqual(actual.value.indices.map { actual.value.palette[Int($0)] }, source.value.indices.map { source.value.palette[Int($0)] })
        XCTAssertEqual(actual.value.objects, source.value.objects)
        XCTAssertEqual(actual.value.entities, source.value.entities)
    }

    func verifyLargePreview() async throws {
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.previewDetail.contains("bounds only"), editing.previewDetail)
        try await verifyOriginal()
        let shown = try await SceneCapture.pixels(viewport.sceneFrame(texture: texture, camera: camera), in: fixture.session)
        XCTAssertGreaterThan(Set(shown).count, 4)
    }

    func verifyLargeRotation() async throws {
        let source = try XCTUnwrap(captured)
        let actual = try await editing.document.readSelection(SelectionRequest(selection: source.value.selection(at: .zero)))
        verifyLargeRotation(actual.value)
    }

    private func verifyLargeRotation(_ actual: BlockClipboard) {
        let index = 91 + 4 * 96 + 96 * 96
        XCTAssertEqual(actual.palette[Int(actual.indices[index])], .init(name: "minecraft:birch_log", properties: ["axis": "z"]))
        XCTAssertEqual(actual.palette[Int(actual.indices[4 + 4 * 96 + 96 * 96])], .air)
        XCTAssertEqual(actual.objects.first?.position, .init(x: 90, y: 1, z: 5))
        XCTAssertEqual(actual.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(actual.entities?.count, 2)
        XCTAssertTrue(actual.entities?.allSatisfy { $0["CustomCow"] == .long(42) } == true)
        XCTAssertEqual(actual.indices.filter { actual.palette[Int($0)] != .air }.count, 96 * 96 + 2)
    }

    func saveAndVerifyReopenedRotation() async throws {
        editing.save()
        await editing.settleCurrentAction()
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty, editing.statusModel.fileMessage)
        let saved = try StructureFormat.read(fixture.file)
        verifyLargeRotation(saved)
    }

    func verifyState(_ expected: BlockState, at chosen: BlockPosition? = nil) async throws {
        let point = chosen ?? point
        let column = try await editing.document.column(point.column)
        XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), expected)
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
    }
}
