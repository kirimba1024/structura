import Assets
import Document
import Editing
import Formats
import Meshing
import Rendering
import Streaming
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SceneEditingRegressionTests: XCTestCase {
    func testEntityIsolationKeepsItsIdentityCoordinatesAndSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entities = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        editing.select(entities[0])
        await editing.waitForSelection()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertEqual(copy.selectedEntity?.id, entities[0].id)
        XCTAssertEqual(copy.selectedEntity?.data["UUID"], entities[0].data["UUID"])
        XCTAssertNotEqual(copy.selectedEntity?.position, entities[0].position)
        XCTAssertEqual(editing.selectedEntity, entities[0])
        XCTAssertNil(editing.isolationEntity)
        XCTAssertFalse(copy.document === editing.document)
        child.isolateSelection()
        XCTAssertTrue(child.showsScene)
        XCTAssertEqual(child.editorMode, .select)
        XCTAssertTrue(child.isIsolatedWorkspace)
        child.escapeWorkspace()
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(editing.selectedEntity, entities[0])
        XCTAssertEqual(session.application.documentSessions.count, 2)
        await session.shutdown()
    }

    func testChangingTheEntityInsideTheSameIsolatedBoundsRefreshesTheTargetMask() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entities = try WorldEntity.read(.list(type: 10, fixture.value.entities ?? []))
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.isolationEntity = entities[0]
        editing.isolation = bounds
        await editing.isolationWork.wait()
        editing.isolationEntity = entities[1]
        await editing.isolationWork.wait()
        let mask = try XCTUnwrap(editing.isolationMask)
        let column = try await editing.document.column(bounds.lower.column)
        let visible = try mask.column(try XCTUnwrap(column))
        XCTAssertEqual(visible.entities.map(\.data), [entities[1].data])
        await session.shutdown()
    }
    func testIsolateCameraMovementLeavesTheOriginalCameraAndTerrainAlone() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        try await verifyIsolatedCameraAndTerrain(in: fixture.session)
        await fixture.session.shutdown()
    }

    private func verifyIsolatedCameraAndTerrain(in session: DocumentSession) async throws {
        let editing = try XCTUnwrap(session.editing)
        let coordinator = try XCTUnwrap(session.coordinator)
        let camera = session.cameraPresentation
        let before = try await terrainCounts(coordinator, settled: true)
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        child.moveCamera(to: SIMD3(10000, 30, 10000))
        for _ in 0..<20 { await Task.yield() }
        let moved = try await terrainCounts(coordinator)
        XCTAssertEqual(moved.requested, before.requested)
        XCTAssertEqual(moved.loaded, before.loaded)
        XCTAssertEqual(moved.meshBuilds, before.meshBuilds)
        XCTAssertEqual(moved.active, 0)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(session.cameraPresentation, camera)
    }

    private struct TerrainCounts {
        let requested: Int
        let loaded: Int
        let meshBuilds: Int
        let active: Int
    }

    private func terrainCounts(_ coordinator: TerrainCoordinator, settled: Bool = false) async throws -> TerrainCounts {
        let value = settled ? try await waitForTerrain(coordinator) : await coordinator.statistics()
        return TerrainCounts(requested: value.requested, loaded: value.loaded, meshBuilds: value.products.meshBuilds, active: value.active)
    }
    func testEscapeCancelsPendingMoveBeforeLeavingIsolateAndRejectsItsLateGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        copy.copy(.move)
        child.escapeWorkspace()
        XCTAssertNil(editing.isolation)
        XCTAssertNotNil(child.editing?.isolation)
        XCTAssertNil(session.sheet)
        await copy.waitForAction()
        XCTAssertNil(copy.preview)
        XCTAssertFalse(copy.isStamping)
        XCTAssertTrue(child.hasSelection)
        child.escapeWorkspace()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertFalse(child.hasSelection)
        child.escapeWorkspace()
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertTrue(child.returnToParentWorkspace())
        XCTAssertNil(session.workshop.activeEditor)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }
    func testEdgeEraseClipsItsStrokeWithoutGrowingTheSavedStructure() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        XCTAssertEqual(editing.buildPlaneY, 0)
        XCTAssertEqual(editing.editingBounds?.lower.y, -16)
        editing.choosePointerTool(.erase)
        editing.brushModel.brushRadius = 2
        editing.setApplyImmediately(false)
        let point = BlockPosition(x: bounds.upper.x, y: 0, z: 4)
        let ray = BlockRay(origin: point.vector + SIMD3(0.5, 6, 0.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        await editing.waitForAction()
        guard case .edit(let edit, _, _) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertFalse(edit.expandsStructure)
        XCTAssertTrue(bounds.contains(edit.selection.lower))
        XCTAssertTrue(bounds.contains(edit.selection.upper))
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, bounds)
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureFormat.read(fixture.file).size, fixture.value.size)
        await fixture.session.shutdown()
    }

    func testPasteBeyondTheEdgeGrowsAndUndoRestoresTheOriginalBounds() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        let source = BlockPosition(x: 5, y: 1, z: 5)
        let target = BlockPosition(x: 36, y: 1, z: 5)
        editing.choose(source, extending: false)
        await editing.waitForSelection()
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        editing.setApplyImmediately(true)
        try editing.stamp(at: target)
        await editing.waitForAction()
        XCTAssertTrue(editing.documentBounds?.contains(target) == true, editing.statusModel.message)
        let value = try await editing.document.readSelection(BlockSelection(target, target))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:chest")
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.map(\.label), ["Paste"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, bounds)
        await fixture.session.shutdown()
    }

    func testCatalogKeepsThePlacementModeAndOpeningResetsItsPanel() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = false
        session.choosePalette("minecraft:copper_block", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertFalse(editing.brushModel.placeBlocks)
        editing.brushModel.placeBlocks = true
        session.choosePalette("minecraft:gold_block", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertTrue(editing.brushModel.placeBlocks)
        XCTAssertTrue(session.paintCatalogShown)
        session.open(fixture.file, preparedMaterials: editing.exportMaterials)
        await session.waitForOpening()
        XCTAssertFalse(session.paintCatalogShown)
        await session.shutdown()
    }

    func testShowWorldFocusesTheParentInsteadOfTheDepartingDraft() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        var parentFocus = 0
        var childFocus = 0
        session.focusScene = { parentFocus += 1 }
        child.focusScene = { childFocus += 1 }
        child.showWorld()
        XCTAssertEqual(parentFocus, 1)
        XCTAssertEqual(childFocus, 0)
        XCTAssertNil(session.workshop.activeEditor)
        await session.shutdown()
    }

    func testIsolatedErasePreviewAndStrokeLeaveHiddenNeighborsUntouched() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        try await verifyIsolatedEraseAndNeighbors(in: fixture.session)
        await fixture.session.shutdown()
    }

    private func verifyIsolatedEraseAndNeighbors(in session: DocumentSession) async throws {
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 10, y: 0, z: 4)
        editing.select(BlockSelection(point, point))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        child.chooseIsolateTool(.erase)
        copy.brushModel.brushRadius = 2
        copy.setApplyImmediately(true)
        copy.hoverBrush(at: .zero)
        await copy.brushHoverWork.wait()
        await copy.previewWork.wait()
        guard case .edit(let hint, _, _) = copy.placement.hint else { return XCTFail("Missing erase preview") }
        let cells = try XCTUnwrap(hint.cells)
        XCTAssertTrue(cells.contains(.zero))
        XCTAssertEqual(cells.count, 20)
        XCTAssertTrue(cells.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.z >= 0 && $0.x * $0.x + $0.y * $0.y + $0.z * $0.z <= 6 })
        let ray = BlockRay(origin: SIMD3(0.5, 6, 0.5), direction: SIMD3(0, -1, 0))
        copy.beginStroke(ray)
        copy.releaseStroke(ray)
        await copy.waitForStroke()
        await copy.waitForAction()
        let contents = try await copy.document.readSelection(BlockSelection(.zero, .zero))
        XCTAssertTrue(contents.state(.zero)?.isAir == true)
        let original = try await editing.document.readSelection(BlockSelection(point, point + SIMD3(1, 0, 0)))
        XCTAssertEqual(original.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(original.state(.init(x: 1, y: 0, z: 0))?.name, "minecraft:stone")
        XCTAssertEqual(copy.statusModel.history.entries.count, 1)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        copy.undo()
        await copy.waitForAction()
        let restored = try await copy.document.readSelection(BlockSelection(.zero, .zero))
        XCTAssertEqual(restored.state(.zero)?.name, "minecraft:stone")
    }

    func testSelectionInformationCountsTheCurrentCuboidAndClearsWithSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        await editing.waitForSelection()
        await editing.projections.waitUntilIdle()
        let summary = try XCTUnwrap(editing.projections.composition)
        XCTAssertEqual(summary.blocks, 257)
        XCTAssertEqual(summary.entities, 2)
        XCTAssertEqual(summary.blockData, 1)
        XCTAssertEqual(summary.air, bounds.volume - 257)
        editing.clear()
        await editing.projections.waitUntilIdle()
        XCTAssertNil(editing.projections.composition)
        await fixture.session.shutdown()
    }

    func testEffectPlaybackPausesAndRestartsWithoutAdvancingTheDocument() {
        let playback = EffectPlayback(at: 100)
        XCTAssertEqual(playback.time(at: 102), 2)
        playback.toggle(at: 102)
        XCTAssertEqual(playback.time(at: 200), 2)
        playback.toggle(at: 200)
        XCTAssertEqual(playback.time(at: 201), 3)
        playback.restart(at: 201)
        XCTAssertEqual(playback.time(at: 202), 1)
    }

    func testPlacementNeverCombinesThePreviousSelectionWithTheNewGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        let block = BlockClipboard(
            dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        try editing.placeIndividual(block)
        XCTAssertEqual(editing.overlay?.selection, editing.presentedPreview?.proposal.extent)
        XCTAssertNil(editing.sceneEntity)
        XCTAssertNil(editing.sceneEntityShape)
        await editing.previewWork.wait()
        let ready = try XCTUnwrap(editing.presentedPreview)
        XCTAssertEqual(editing.overlay?.selection, ready.proposal.extent)
        XCTAssertNil(editing.sceneEntity)
        XCTAssertNil(editing.sceneEntityShape)
        await fixture.session.shutdown()
    }

    func testEntityFocusKeepsTheRegionAndIsolationUsesTheFocusedEntity() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        XCTAssertEqual(editing.selectedEntity, entity)
        XCTAssertEqual(editing.regionRequest?.selection, bounds)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertNil(child.worldDayTime)
        XCTAssertEqual(child.sceneDimension, "")
        XCTAssertNil(editing.isolationEntity)
        XCTAssertFalse(copy.document === editing.document)
        XCTAssertEqual(copy.documentBounds?.lower, .zero)
        XCTAssertEqual(copy.selectedEntity?.id, entity.id)
        XCTAssertEqual(copy.selectedEntity?.data["UUID"], entity.data["UUID"])
        XCTAssertEqual(editing.regionRequest?.selection, bounds)
        await session.shutdown()
    }

    func testPlacingTheSelectedCopyReturnsFromAPanelWithTheStructureBrush() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let room = try XCTUnwrap(session.workshop.activeEditor)
        room.openTools(.history)
        try await session.workshop.placeInDocument()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.canPaintStructure)
        XCTAssertEqual(editing.paintClipboard?.size, fixture.value.size)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testEscapeClearsTheIsolatedEntityAndExplicitReturnKeepsTheSourceRegion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertNil(editing.isolation)
        XCTAssertTrue(child.showsScene)
        XCTAssertTrue(child.canOrbitScene)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        copy.select(entity)
        child.escapeWorkspace()
        XCTAssertNil(copy.selectedEntity)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(editing.isolation)
        XCTAssertTrue(session.showsScene)
        XCTAssertNil(session.sheet)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.regionRequest?.selection, bounds)
        await session.shutdown()
    }

    func testBrushHoverShowsTheMaterialWithoutCreatingAnEditAndClearsOnLeavingTheScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.chooseMaterial("minecraft:stone")
        editing.choosePointerTool(.paint)
        let before = await editing.document.revision
        let point = BlockPosition(x: 3, y: 1, z: 4)
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertEqual(editing.placement.hint?.extent.lower, point)
        let after = await editing.document.revision
        XCTAssertEqual(after, before)
        editing.hoverBrush(at: nil)
        await editing.previewWork.wait()
        XCTAssertNil(editing.placement.hint)
        XCTAssertNil(editing.presentedPreview)
        await fixture.session.shutdown()
    }

    func testEraseHoverRefreshesItsTargetsAndMatchesTheStroke() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 10, y: 0, z: 4)
        editing.choosePointerTool(.erase)
        editing.setApplyImmediately(false)
        editing.brushModel.eraseBlocks = false
        editing.brushModel.eraseCreatures = true
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        guard case .edit(let creatures, _, _) = editing.placement.hint else { return XCTFail("Missing erase hover") }
        XCTAssertFalse(creatures.changesBlocks)
        XCTAssertTrue(creatures.removeCreatures)
        XCTAssertFalse(creatures.removeItems)

        editing.brushModel.eraseCreatures = false
        editing.brushModel.eraseItems = true
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        guard case .edit(let items, _, _) = editing.placement.hint else { return XCTFail("Missing refreshed erase hover") }
        XCTAssertFalse(items.changesBlocks)
        XCTAssertFalse(items.removeCreatures)
        XCTAssertTrue(items.removeItems)

        let ray = BlockRay(origin: point.vector + SIMD3(0.5, 6, 0.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        guard case .edit(let stroke, _, _) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(stroke.changesBlocks, items.changesBlocks)
        XCTAssertEqual(stroke.removeCreatures, items.removeCreatures)
        XCTAssertEqual(stroke.removeItems, items.removeItems)
        XCTAssertEqual(stroke.cells, items.cells)
        await fixture.session.shutdown()
    }

    func testPaintHoverTrimsTheMaterialLikeTheStroke() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 10, y: 0, z: 4)
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = false
        editing.setApplyImmediately(false)
        editing.chooseMaterial("  minecraft:gold_block \n")
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        guard case .edit(let hover, _, _) = editing.placement.hint else { return XCTFail("Missing paint hover") }
        XCTAssertEqual(hover.state.name, "minecraft:gold_block")
        let ray = BlockRay(origin: point.vector + SIMD3(0.5, 6, 0.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        guard case .edit(let stroke, _, _) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(stroke.state, hover.state)
        XCTAssertEqual(stroke.cells, hover.cells)
        await fixture.session.shutdown()
    }

    func testEraseHoverDoesNotRequireAValidPaintMaterial() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choosePointerTool(.erase)
        editing.chooseMaterial("unknown:paint_material")
        editing.hoverBrush(at: BlockPosition(x: 10, y: 0, z: 4))
        await editing.brushHoverWork.wait()
        guard case .edit(let hover, _, _) = editing.placement.hint else { return XCTFail("Missing erase hover") }
        XCTAssertTrue(hover.state.isAir)
        XCTAssertTrue(hover.changesBlocks)
        await fixture.session.shutdown()
    }

    func testCreatureEraseHoverAndStrokePickTheSameCellAboveTheGround() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.startSelecting()
        editing.choosePointerTool(.erase)
        editing.setApplyImmediately(false)
        editing.brushModel.eraseBlocks = false
        editing.brushModel.eraseCreatures = true
        let ray = fixture.ray(2.1)
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        await editing.brushHoverWork.wait()
        guard case .edit(let hover, _, _) = editing.placement.hint else { return XCTFail("Missing creature hover") }
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        guard case .edit(let stroke, _, _) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(hover.selection, stroke.selection)
        XCTAssertEqual(hover.cells, stroke.cells)
        XCTAssertEqual(hover.selection.lower.y, 1)
        await session.shutdown()
    }

    func testBuildBeyondTheSourceGrowsAndUndoesAsOneCommand() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let before = try XCTUnwrap(editing.documentBounds)
        let point = BlockPosition(x: 36, y: 10, z: 4)
        editing.chooseMaterial("minecraft:stone")
        editing.choosePointerTool(.paint)
        editing.brushModel.planeY = point.y
        editing.brushModel.placeBlocks = true
        editing.setApplyImmediately(true)
        let ray = AsyncTestCheckpoint(BlockRay(origin: point.vector + SIMD3(0.5, 8, 0.5), direction: SIMD3(0, -1, 0)))
        editing.beginStroke(ray.value)
        editing.releaseStroke(ray.value)
        await editing.waitForStroke()
        await editing.waitForAction()
        XCTAssertNil(editing.preview, editing.statusModel.message)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertTrue(editing.documentBounds?.contains(point) == true)
        let built = AsyncTestCheckpoint(try await editing.document.readSelection(BlockSelection(point, point)))
        XCTAssertEqual(built.value.state(.zero)?.name, "minecraft:stone")
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds, before)
        let undone = try await editing.document.column(point.column)
        XCTAssertNil(undone)
        editing.redo()
        await editing.waitForAction()
        try await editing.saveAccepted()
        let saved = AsyncTestCheckpoint(try StructureFormat.read(fixture.file))
        XCTAssertEqual(saved.value.size, editing.documentBounds?.dimensions)
        XCTAssertEqual(saved.value.state(point)?.name, "minecraft:stone")
        XCTAssertEqual(saved.value.objects.first?.data["CustomChest"], .long(99))
        await fixture.session.shutdown()
    }

    func testIsolatedBuildingChangesOnlyItsOwnDocumentAndReturningPreservesUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 10, y: 0, z: 4)
        editing.select(BlockSelection(point, point))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        copy.chooseMaterial("minecraft:gold_block")
        copy.choosePointerTool(.paint)
        copy.setApplyImmediately(true)
        copy.brushModel.planeY = 1
        copy.brushModel.placeBlocks = true
        let bounds = copy.documentBounds
        let target = BlockPosition(x: 7, y: 1, z: 0)
        let ray = BlockRay(origin: target.vector + SIMD3(0.5, 6, 0.5), direction: SIMD3(0, -1, 0))
        copy.beginStroke(ray)
        copy.releaseStroke(ray)
        await copy.waitForStroke()
        await copy.waitForAction()
        XCTAssertTrue(copy.documentBounds?.contains(target) == true)
        await copy.isolationWork.wait()
        XCTAssertNotNil(copy.isolatedTerrain, copy.statusModel.message)
        let contents = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(contents.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(contents.state(target)?.name, "minecraft:gold_block")
        copy.choosePointerTool(.select)
        try copy.placeIndividual(BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: []))
        let preview = try XCTUnwrap(copy.preview)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(copy.preview?.placement?.origin, preview.placement?.origin)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let accepted = try await editing.document.readSelection(BlockSelection(point, point + SIMD3(7, 1, 0)))
        XCTAssertTrue(accepted.state(.init(x: 7, y: 1, z: 0))?.isAir == true)
        session.workshop.resume(child)
        XCTAssertTrue(session.workshop.activeEditor === child)
        copy.cancel()
        copy.undo()
        await copy.waitForAction()
        XCTAssertEqual(copy.documentBounds, bounds)
        child.showWorld()
        XCTAssertTrue(session.showsScene)
        await session.shutdown()
    }

    func testWeatherPreviewPreservesClockAndLegacyWeatherOff() throws {
        let saved = WorldEnvironment(time: 18000, raining: false, thundering: false)
        XCTAssertEqual(WeatherPreview.world.environment(saved), saved)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.time, 18000)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.raining, true)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.thundering, false)
        XCTAssertEqual(WeatherPreview.thunder.environment(saved)?.thundering, true)
        XCTAssertEqual(WeatherPreview.clear.environment(saved)?.raining, false)
        var view = ViewOptions()
        view.weather = false
        XCTAssertEqual(view.effectiveWeather, .clear)
        view.weatherMode = .rain
        XCTAssertEqual(view.effectiveWeather, .rain)
        XCTAssertEqual(try JSONDecoder().decode(ViewOptions.self, from: JSONEncoder().encode(view)), view)
    }

    func testOpeningAndPlacingASchematicKeepsItsSourceAvailable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        try await session.workshop.openForEditing(fixture.file)
        try await session.workshop.placeInDocument()
        XCTAssertTrue(session.showsScene)
        XCTAssertFalse(session.workshop.active)
        XCTAssertNotNil(session.workshop.editor?.editing)
        XCTAssertTrue(editing.canPaintStructure)
        XCTAssertEqual(editing.paintClipboard?.size, fixture.value.size)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.placementAnchor, BlockPosition(x: fixture.value.size.x / 2, y: 0, z: fixture.value.size.z / 2))
        await session.shutdown()
    }

    func testImportFromTheChangedFilesReportReturnsToCursorPlacementWithoutChangingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let before = await editing.document.revision
        session.openTools(.changedFiles)
        session.pasteStructure(from: fixture.file)
        await editing.settleCurrentAction()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.isStamping)
        XCTAssertEqual(editing.paintClipboard?.size, fixture.value.size)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.canPaintStructure)
        let after = await editing.document.revision
        XCTAssertEqual(after, before)
        await session.shutdown()
    }
}
