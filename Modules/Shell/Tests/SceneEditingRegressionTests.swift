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
    func testExpandingAnEntityOpensOnlyItsIndependentCopyAndKeepsTheOriginalSelection() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let entities = try WorldEntity.read(.list(type: 10,fixture.value.entities ?? []))
        editing.select(entities[0]); await editing.waitForSelection()
        session.isolateSelection(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        let contents = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertTrue(contents.isEntityOnly)
        XCTAssertEqual(contents.entities?.count,1)
        XCTAssertEqual(copy.selectedEntity?.data["UUID"],entities[0].data["UUID"])
        XCTAssertEqual(copy.selectedEntity?.position.x ?? -1,0.1,accuracy: 0.000001)
        XCTAssertEqual(copy.selectedEntity?.position.y,0)
        XCTAssertEqual(copy.selectedEntity?.position.z,0.5)
        XCTAssertEqual(editing.selectedEntity,entities[0]); XCTAssertNil(editing.isolation)
        child.isolateSelection()
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(editing.selectedEntity,entities[0])
        await session.shutdown()
    }

    func testChangingTheEntityInsideTheSameIsolatedBoundsRefreshesTheTargetMask() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let entities = try WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])),bounds = try XCTUnwrap(editing.documentBounds)
        editing.isolationEntity = entities[0]; editing.isolation = bounds
        await editing.isolationWork.wait()
        editing.isolationEntity = entities[1]
        await editing.isolationWork.wait()
        let mask = try XCTUnwrap(editing.isolationMask),column = try await editing.document.column(bounds.lower.column)
        let visible = try mask.column(try XCTUnwrap(column))
        XCTAssertEqual(visible.entities.map(\.data),[entities[1].data])
        await session.shutdown()
    }
    func testIsolateCameraMovementLeavesTheOriginalCameraAndTerrainAlone() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        try await verifyIsolatedCameraAndTerrain(in: fixture.session)
        await fixture.session.shutdown()
    }

    private func verifyIsolatedCameraAndTerrain(in session: DocumentSession) async throws {
        let editing = try XCTUnwrap(session.editing),coordinator = try XCTUnwrap(session.coordinator)
        let camera = session.cameraPresentation
        let before = try await terrainCounts(coordinator,settled: true)
        editing.select(try XCTUnwrap(editing.documentBounds)); session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        child.moveCamera(to: SIMD3(10000,30,10000))
        for _ in 0..<20 { await Task.yield() }
        let moved = try await terrainCounts(coordinator)
        XCTAssertEqual(moved.requested,before.requested)
        XCTAssertEqual(moved.loaded,before.loaded)
        XCTAssertEqual(moved.meshBuilds,before.meshBuilds)
        XCTAssertEqual(moved.active,0)
        child.escapeWorkspace()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(editing.isolation)
        XCTAssertEqual(session.cameraPresentation,camera)
    }

    private struct TerrainCounts {
        let requested: Int
        let loaded: Int
        let meshBuilds: Int
        let active: Int
    }

    private func terrainCounts(_ coordinator: TerrainCoordinator,settled: Bool = false) async throws -> TerrainCounts {
        let value = settled ? try await waitForTerrain(coordinator) : await coordinator.statistics()
        return TerrainCounts(requested: value.requested,loaded: value.loaded,meshBuilds: value.products.meshBuilds,active: value.active)
    }
    func testEscapeCancelsPendingMoveBeforeLeavingIsolateAndRejectsItsLateGhost() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds)); session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        copy.copy(.move)
        child.escapeWorkspace()
        XCTAssertNil(editing.isolation)
        XCTAssertTrue(session.workshop.activeEditor === child)
        XCTAssertNil(session.sheet)
        await copy.waitForAction()
        XCTAssertNil(copy.preview)
        XCTAssertFalse(copy.isStamping)
        child.escapeWorkspace()
        XCTAssertNil(session.workshop.activeEditor)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }
    func testEdgeEraseClipsItsStrokeWithoutGrowingTheSavedStructure() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),bounds = try XCTUnwrap(editing.documentBounds)
        XCTAssertEqual(editing.buildPlaneY,0)
        XCTAssertEqual(editing.editingBounds?.lower.y,-16)
        editing.choosePointerTool(.erase); editing.brushModel.brushRadius = 2; editing.setApplyImmediately(false)
        let point = BlockPosition(x: bounds.upper.x,y: 0,z: 4),ray = BlockRay(origin: point.vector+SIMD3(0.5,6,0.5),direction: SIMD3(0,-1,0))
        editing.beginStroke(ray); editing.releaseStroke(ray); await editing.waitForStroke(); await editing.waitForAction()
        guard case .edit(let edit,_,_) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertFalse(edit.expandsStructure)
        XCTAssertTrue(bounds.contains(edit.selection.lower)); XCTAssertTrue(bounds.contains(edit.selection.upper))
        editing.apply(); await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds,bounds)
        try await editing.saveAccepted()
        XCTAssertEqual(try StructureFormat.read(fixture.file).size,fixture.value.size)
        await fixture.session.shutdown()
    }

    func testDuplicateBeyondTheEdgeGrowsAndUndoRestoresTheOriginalBounds() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),bounds = try XCTUnwrap(editing.documentBounds)
        let source = BlockPosition(x: 5,y: 1,z: 5),target = BlockPosition(x: 36,y: 1,z: 5)
        editing.choose(source,extending: false); await editing.waitForSelection()
        editing.copy(.stamp); await editing.waitForAction(); editing.setApplyImmediately(true)
        try editing.stamp(at: target); await editing.waitForAction()
        XCTAssertTrue(editing.documentBounds?.contains(target) == true,editing.statusModel.message)
        let value = try await editing.document.readSelection(BlockSelection(target,target))
        XCTAssertEqual(value.state(.zero)?.name,"minecraft:chest")
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        editing.undo(); await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds,bounds)
        await fixture.session.shutdown()
    }

    func testCatalogKeepsThePlacementModeAndOpeningResetsItsPanel() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint); editing.brushModel.placeBlocks = false
        session.choosePalette("minecraft:copper_block",kind: .block); await session.palettePlacement.wait()
        XCTAssertFalse(editing.brushModel.placeBlocks)
        editing.brushModel.placeBlocks = true
        session.choosePalette("minecraft:gold_block",kind: .block); await session.palettePlacement.wait()
        XCTAssertTrue(editing.brushModel.placeBlocks)
        XCTAssertTrue(session.paintCatalogShown)
        session.open(fixture.file,preparedMaterials: editing.exportMaterials); await session.waitForOpening()
        XCTAssertFalse(session.paintCatalogShown)
        await session.shutdown()
    }

    func testShowWorldFocusesTheParentInsteadOfTheDepartingDraft() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.workshop.createEmpty(); await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        var parentFocus = 0,childFocus = 0
        session.focusScene = { parentFocus += 1 }; child.focusScene = { childFocus += 1 }
        child.showWorld()
        XCTAssertEqual(parentFocus,1); XCTAssertEqual(childFocus,0)
        XCTAssertNil(session.workshop.activeEditor)
        await session.shutdown()
    }

    func testIsolatedErasePreviewAndStrokeLeaveHiddenNeighborsUntouched() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        try await verifyIsolatedEraseAndNeighbors(in: fixture.session)
        await fixture.session.shutdown()
    }

    private func verifyIsolatedEraseAndNeighbors(in session: DocumentSession) async throws {
        let editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 10,y: 0,z: 4)
        editing.select(BlockSelection(point,point)); session.isolateSelection(); await session.workshop.waitUntilReady()
        let copy = try XCTUnwrap(session.workshop.activeEditor?.editing)
        copy.choosePointerTool(.erase); copy.brushModel.brushRadius = 2; copy.setApplyImmediately(true)
        try await verifyClippedErasePreview(in: copy)
        try await verifyEraseStroke(in: copy)
        try await verifyUnchangedNeighbors(in: editing,at: point)
        try await verifyRestoredErase(in: copy)
    }

    private func verifyClippedErasePreview(in copy: EditingSession) async throws {
        copy.hoverBrush(at: .zero); await copy.brushHoverWork.wait(); await copy.previewWork.wait()
        guard case .edit(let hint,_,_) = copy.placement.hint else { return XCTFail("Missing erase preview") }
        XCTAssertEqual(hint.cells,Set([.zero]))
    }

    private func verifyEraseStroke(in copy: EditingSession) async throws {
        let ray = BlockRay(origin: SIMD3(0.5,6,0.5),direction: SIMD3(0,-1,0))
        copy.beginStroke(ray); copy.releaseStroke(ray)
        await copy.waitForStroke(); await copy.waitForAction()
        let erased = try await copy.document.readSelection(BlockSelection(.zero,.zero))
        XCTAssertTrue(erased.state(.zero)?.isAir == true)
        XCTAssertEqual(copy.statusModel.history.entries.count,1)
    }

    private func verifyUnchangedNeighbors(in editing: EditingSession,at point: BlockPosition) async throws {
        let contents = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point,point+SIMD3(1,0,0))))
        XCTAssertEqual(contents.value.state(.zero)?.name,"minecraft:stone")
        XCTAssertEqual(contents.value.state(BlockPosition(x: 1,y: 0,z: 0))?.name,"minecraft:stone")
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
    }

    private func verifyRestoredErase(in copy: EditingSession) async throws {
        copy.undo(); await copy.waitForAction()
        let restored = try await copy.document.readSelection(BlockSelection(.zero,.zero))
        XCTAssertEqual(restored.state(.zero)?.name,"minecraft:stone")
    }

    func testSelectionInformationCountsTheCurrentCuboidAndClearsWithSelection() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds); await editing.waitForSelection(); await editing.projections.waitUntilIdle()
        let summary = try XCTUnwrap(editing.projections.composition)
        XCTAssertEqual(summary.blocks,257); XCTAssertEqual(summary.entities,2); XCTAssertEqual(summary.blockData,1)
        XCTAssertEqual(summary.air,bounds.volume-257)
        editing.clear(); await editing.projections.waitUntilIdle()
        XCTAssertNil(editing.projections.composition)
        await fixture.session.shutdown()
    }

    func testEffectPlaybackPausesAndRestartsWithoutAdvancingTheDocument() {
        let playback = EffectPlayback(at: 100)
        XCTAssertEqual(playback.time(at: 102),2)
        playback.toggle(at: 102)
        XCTAssertEqual(playback.time(at: 200),2)
        playback.toggle(at: 200)
        XCTAssertEqual(playback.time(at: 201),3)
        playback.restart(at: 201)
        XCTAssertEqual(playback.time(at: 202),1)
    }

    func testPlacementNeverCombinesThePreviousSelectionWithTheNewGhost() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        editing.select(entity); await editing.waitForSelection()
        let block = BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: [0],objects: [])
        try editing.placeIndividual(block)
        XCTAssertNil(editing.overlay)
        XCTAssertNil(editing.sceneEntity)
        XCTAssertNil(editing.sceneEntityShape)
        await editing.previewWork.wait()
        let ready = try XCTUnwrap(editing.presentedPreview)
        XCTAssertEqual(editing.overlay?.selection,ready.proposal.extent)
        XCTAssertNil(editing.sceneEntity)
        XCTAssertNil(editing.sceneEntityShape)
        await fixture.session.shutdown()
    }

    func testEntityFocusKeepsTheRegionAndEditCopyCapturesThatRegion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.inheritedEnvironment = WorldEnvironment(time: 10620,raining: true,thundering: false)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        let expected = try await editing.document.readSelection(bounds)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        editing.select(entity)
        XCTAssertEqual(editing.selectedEntity,entity)
        XCTAssertEqual(editing.regionRequest?.selection,bounds)
        session.workshop.editSelected()
        await session.workshop.waitUntilReady()
        let copy = try XCTUnwrap(session.workshop.editor?.editing)
        XCTAssertEqual(session.workshop.editor?.worldDayTime,10620)
        let copyBounds = try XCTUnwrap(copy.documentBounds)
        let actual = try await copy.document.readSelection(copyBounds)
        XCTAssertEqual(actual.size,expected.size)
        XCTAssertEqual(actual.indices,expected.indices)
        XCTAssertEqual(actual.entities,expected.entities)
        await session.shutdown()
    }

    func testPlacingTheSelectedCopyReturnsFromAPanelWithACursorGhost() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.workshop.editSelected()
        await session.workshop.waitUntilReady()
        session.openTools(.structure)
        session.workshop.returnToDocument()
        session.openTools(.structure)
        try await session.workshop.placeInDocument()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size,fixture.value.size)
        await session.shutdown()
    }

    func testEscapeLeavesIsolateInOnePressEvenWithAnEntityFocusedInsideTheRegion() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let bounds = try XCTUnwrap(editing.documentBounds)
        editing.select(bounds)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        XCTAssertNil(editing.isolation)
        XCTAssertTrue(child.showsScene)
        XCTAssertTrue(child.canOrbitScene)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        copy.select(entity)
        child.escapeWorkspace()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertNil(editing.isolation)
        XCTAssertTrue(session.showsScene)
        XCTAssertNil(session.sheet)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection,bounds)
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
        let point = BlockPosition(x: 3,y: 1,z: 4)
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertNotNil(editing.presentedPreview?.render)
        XCTAssertEqual(editing.placement.hint?.extent.lower,point)
        let after = await editing.document.revision
        XCTAssertEqual(after,before)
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
        let point = BlockPosition(x: 10,y: 0,z: 4)
        editing.choosePointerTool(.erase)
        editing.setApplyImmediately(false)
        editing.brushModel.eraseBlocks = false
        editing.brushModel.eraseCreatures = true
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        guard case .edit(let creatures,_,_) = editing.placement.hint else { return XCTFail("Missing erase hover") }
        XCTAssertFalse(creatures.changesBlocks)
        XCTAssertTrue(creatures.removeCreatures)
        XCTAssertFalse(creatures.removeItems)

        editing.brushModel.eraseCreatures = false
        editing.brushModel.eraseItems = true
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        guard case .edit(let items,_,_) = editing.placement.hint else { return XCTFail("Missing refreshed erase hover") }
        XCTAssertFalse(items.changesBlocks)
        XCTAssertFalse(items.removeCreatures)
        XCTAssertTrue(items.removeItems)

        let ray = BlockRay(origin: point.vector+SIMD3(0.5,6,0.5),direction: SIMD3(0,-1,0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        guard case .edit(let stroke,_,_) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(stroke.changesBlocks,items.changesBlocks)
        XCTAssertEqual(stroke.removeCreatures,items.removeCreatures)
        XCTAssertEqual(stroke.removeItems,items.removeItems)
        XCTAssertEqual(stroke.cells,items.cells)
        await fixture.session.shutdown()
    }

    func testPaintHoverTrimsTheMaterialLikeTheStroke() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 10,y: 0,z: 4)
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = false
        editing.setApplyImmediately(false)
        editing.chooseMaterial("  minecraft:gold_block \n")
        editing.hoverBrush(at: point)
        await editing.brushHoverWork.wait()
        guard case .edit(let hover,_,_) = editing.placement.hint else { return XCTFail("Missing paint hover") }
        XCTAssertEqual(hover.state.name,"minecraft:gold_block")
        let ray = BlockRay(origin: point.vector+SIMD3(0.5,6,0.5),direction: SIMD3(0,-1,0))
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        guard case .edit(let stroke,_,_) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(stroke.state,hover.state)
        XCTAssertEqual(stroke.cells,hover.cells)
        await fixture.session.shutdown()
    }

    func testEraseHoverDoesNotRequireAValidPaintMaterial() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choosePointerTool(.erase)
        editing.chooseMaterial("unknown:paint_material")
        editing.hoverBrush(at: BlockPosition(x: 10,y: 0,z: 4))
        await editing.brushHoverWork.wait()
        guard case .edit(let hover,_,_) = editing.placement.hint else { return XCTFail("Missing erase hover") }
        XCTAssertTrue(hover.state.isAir)
        XCTAssertTrue(hover.changesBlocks)
        await fixture.session.shutdown()
    }

    func testCreatureEraseHoverAndStrokePickTheSameCellAboveTheGround() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.startSelecting()
        editing.choosePointerTool(.erase)
        editing.setApplyImmediately(false)
        editing.brushModel.eraseBlocks = false
        editing.brushModel.eraseCreatures = true
        let ray = fixture.ray(2.1)
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        await editing.brushHoverWork.wait()
        guard case .edit(let hover,_,_) = editing.placement.hint else { return XCTFail("Missing creature hover") }
        editing.beginStroke(ray)
        editing.releaseStroke(ray)
        await editing.waitForStroke()
        guard case .edit(let stroke,_,_) = editing.preview else { return XCTFail(editing.statusModel.message) }
        XCTAssertEqual(hover.selection,stroke.selection)
        XCTAssertEqual(hover.cells,stroke.cells)
        XCTAssertEqual(hover.selection.lower.y,1)
        await session.shutdown()
    }

    func testBuildBeyondTheSourceGrowsAndUndoesAsOneCommand() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),before = try XCTUnwrap(editing.documentBounds)
        let point = BlockPosition(x: 36,y: 10,z: 4)
        editing.chooseMaterial("minecraft:stone"); editing.choosePointerTool(.paint)
        editing.brushModel.planeY = point.y; editing.brushModel.placeBlocks = true; editing.setApplyImmediately(true)
        let ray = AsyncTestCheckpoint(BlockRay(origin: point.vector+SIMD3(0.5,8,0.5),direction: SIMD3(0,-1,0)))
        editing.beginStroke(ray.value); editing.releaseStroke(ray.value)
        await editing.waitForStroke(); await editing.waitForAction()
        XCTAssertNil(editing.preview,editing.statusModel.message)
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        XCTAssertTrue(editing.documentBounds?.contains(point) == true)
        let built = AsyncTestCheckpoint(try await editing.document.readSelection(BlockSelection(point,point)))
        XCTAssertEqual(built.value.state(.zero)?.name,"minecraft:stone")
        editing.undo(); await editing.waitForAction()
        XCTAssertEqual(editing.documentBounds,before)
        let undone = try await editing.document.column(point.column)
        XCTAssertNil(undone)
        editing.redo(); await editing.waitForAction()
        try await editing.saveAccepted()
        let saved = AsyncTestCheckpoint(try StructureFormat.read(fixture.file))
        XCTAssertEqual(saved.value.size,editing.documentBounds?.dimensions)
        XCTAssertEqual(saved.value.state(point)?.name,"minecraft:stone")
        XCTAssertEqual(saved.value.objects.first?.data["CustomChest"],.long(99))
        await fixture.session.shutdown()
    }

    func testIsolatedBuildingGrowsOnlyTheDraftAndReturningPreservesItsOwnUndo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 10,y: 0,z: 4)
        editing.select(BlockSelection(point,point)); session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor),copy = try XCTUnwrap(child.editing)
        copy.chooseMaterial("minecraft:gold_block"); copy.choosePointerTool(.paint); copy.setApplyImmediately(true)
        copy.brushModel.planeY = 1; copy.brushModel.placeBlocks = true
        let target = BlockPosition(x: 1,y: 1,z: 0),ray = BlockRay(origin: target.vector+SIMD3(0.5,6,0.5),direction: SIMD3(0,-1,0))
        copy.beginStroke(ray); copy.releaseStroke(ray)
        await copy.waitForStroke(); await copy.waitForAction()
        XCTAssertTrue(copy.documentBounds?.contains(target) == true)
        let contents = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(contents.state(.zero)?.name,"minecraft:stone")
        XCTAssertEqual(contents.state(target)?.name,"minecraft:gold_block")
        copy.choosePointerTool(.select)
        try copy.placeIndividual(BlockClipboard(dataVersion: 3955,size: SIMD3(1,1,1),palette: [.air],indices: [0],objects: []))
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertNil(editing.isolation)
        XCTAssertNil(copy.preview)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let accepted = try await editing.document.readSelection(BlockSelection(point,point+SIMD3(1,1,0)))
        XCTAssertEqual(accepted.state(.init(x: 1,y: 1,z: 0))?.isAir,true)
        copy.undo(); await copy.waitForAction()
        XCTAssertEqual(copy.documentBounds,BlockSelection(.zero,.zero))
        XCTAssertTrue(session.showsScene)
        await session.shutdown()
    }

    func testWeatherPreviewPreservesClockAndLegacyWeatherOff() throws {
        let saved = WorldEnvironment(time: 18000,raining: false,thundering: false)
        XCTAssertEqual(WeatherPreview.world.environment(saved),saved)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.time,18000)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.raining,true)
        XCTAssertEqual(WeatherPreview.rain.environment(saved)?.thundering,false)
        XCTAssertEqual(WeatherPreview.thunder.environment(saved)?.thundering,true)
        XCTAssertEqual(WeatherPreview.clear.environment(saved)?.raining,false)
        var view = ViewOptions()
        view.weather = false
        XCTAssertEqual(view.effectiveWeather,.clear)
        view.weatherMode = .rain
        XCTAssertEqual(view.effectiveWeather,.rain)
        XCTAssertEqual(try JSONDecoder().decode(ViewOptions.self,from: JSONEncoder().encode(view)),view)
    }

    func testOpeningASchematicStartsItsGhostInTheWorldAndKeepsItsDraftAvailable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.openTools(.structures)
        try await session.workshop.openForPlacement(fixture.file)
        XCTAssertTrue(session.showsScene)
        XCTAssertFalse(session.workshop.active)
        XCTAssertNotNil(session.workshop.editor?.editing)
        XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size,fixture.value.size)
        XCTAssertEqual(editing.clipboardAnchor,BlockPosition(x: fixture.value.size.x/2,y: 0,z: fixture.value.size.z/2))
        await session.shutdown()
    }

    func testImportFromTheFilesPanelReturnsToCursorPlacementWithoutChangingTheDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let before = await editing.document.revision
        session.openTools(.files)
        session.importClipboard(from: fixture.file)
        await editing.settleCurrentAction()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(editing.placement.followsCursor)
        XCTAssertEqual(editing.preview?.placement?.clipboard.size,fixture.value.size)
        let after = await editing.document.revision
        XCTAssertEqual(after,before)
        await session.shutdown()
    }
}
