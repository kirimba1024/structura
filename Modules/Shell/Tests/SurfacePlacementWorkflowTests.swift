import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Document
@testable import Shell

@MainActor final class SurfacePlacementWorkflowTests: XCTestCase {
    func testHoverAndPaintReplaceGrassAndOneSnowLayerAtTheSameCell() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.input.active = true
        session.input.prefersLook = false
        let point = BlockPosition(x: 9, y: 1, z: 2)
        let ray = AsyncTestCheckpoint(fixture.ray(9.5))
        for (identifier, offset) in [("short_grass", 0), ("fern", 0), ("snow[layers=1]", 0), ("snow[layers=2]", 1)] {
            _ = try await editing.document.fill(BlockSelection(point, point), with: BlockCatalog.resolve(identifier), id: UUID())
            await editing.refreshStatus()
            session.choosePointerTool(.paint)
            editing.brushModel.placeBlocks = true
            editing.brushModel.applyImmediately = false
            editing.chooseMaterial("stone")
            session.hover(ray.value)
            await session.inspection.waitUntilIdle()
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let expected = point + SIMD3(0, offset, 0)
            XCTAssertEqual(session.inspection.block, expected)
            XCTAssertEqual(editing.placement.hint?.selection.lower, expected)
            editing.beginStroke(ray.value)
            editing.releaseStroke(ray.value)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            XCTAssertEqual(editing.preview?.selection.lower, expected)
            let before = await editing.document.history()
            editing.apply()
            await editing.waitForAction()
            let applied = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(expected, expected)))
            let history = await editing.document.history()
            XCTAssertEqual(applied.value.state(.zero)?.name, "minecraft:stone")
            XCTAssertEqual(history.entries.count, before.entries.count + 1)
            editing.undo()
            await editing.waitForAction()
            let restored = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, point)))
            XCTAssertEqual(restored.value.state(.zero), try BlockCatalog.resolve(identifier))
        }
        await session.shutdown()
    }

    func testReplacingEitherHalfOfTallGrassClearsThePartnerAndUndoRestoresBoth() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let lower = BlockPosition(x: 9, y: 15, z: 2)
        let upper = lower + SIMD3(0, 1, 0)
        let plantEdits = try [(lower, "lower"), (upper, "upper")].map { point, half in
            try RegionEdit(selection: BlockSelection(point, point), state: BlockCatalog.resolve("tall_grass[half=\(half)]"))
                .expandingStructure()
        }
        for target in [lower, upper] {
            for index in plantEdits.indices {
                _ = try await editing.document.edit([plantEdits[index]], label: "Fixture plant", id: UUID())
            }
            await editing.refreshStatus()
            editing.choosePointerTool(.paint)
            editing.brushModel.placeBlocks = true
            editing.brushModel.applyImmediately = false
            editing.chooseMaterial("stone")
            let ray = AsyncTestCheckpoint(BlockRay(origin: target.vector + SIMD3(3.5, 0.5, 0.5), direction: SIMD3(-1, 0, 0)))
            editing.beginStroke(ray.value)
            editing.releaseStroke(ray.value)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            XCTAssertNil(editing.previewFailure, editing.previewDetail)
            XCTAssertEqual(editing.preview?.selection, BlockSelection(lower, upper))
            editing.apply()
            await editing.waitForAction()
            let result = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(lower, upper)))
            XCTAssertEqual(result.value.state(.zero)?.name, target == lower ? "minecraft:stone" : "minecraft:air")
            XCTAssertEqual(result.value.state(.init(x: 0, y: 1, z: 0))?.name, target == upper ? "minecraft:stone" : "minecraft:air")
            editing.undo()
            await editing.waitForAction()
            let restored = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(lower, upper)))
            XCTAssertEqual(restored.value.state(.zero)?.properties["half"], "lower")
            XCTAssertEqual(restored.value.state(.init(x: 0, y: 1, z: 0))?.properties["half"], "upper")
        }
        await fixture.session.shutdown()
    }

    func testPairedPaintShowsBothCellsAndAcceptsTheExactCommandWithOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.brushModel.applyImmediately = false
        let point = BlockPosition(x: 9, y: 1, z: 2)
        let soil = point + SIMD3(0, -1, 0)
        _ = try await editing.document.fill(BlockSelection(soil, soil), with: BlockCatalog.resolve("dirt"), id: UUID())
        await editing.refreshStatus()
        let initialHistory = await editing.document.history()
        let ray = fixture.ray(9.5)
        for (identifier, other) in [
            ("oak_door", point + SIMD3(0, 1, 0)), ("red_bed[facing=east]", point + SIMD3(1, 0, 0)),
            ("sunflower", point + SIMD3(0, 1, 0)), ("tall_grass", point + SIMD3(0, 1, 0)),
        ] {
            editing.chooseMaterial(identifier)
            editing.hoverBrush(at: point, surface: .init(normal: .up))
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint?.validatedEdits().first)
            XCTAssertEqual(hint.cells, [point, other])
            XCTAssertEqual(hint.pairedPlacement, [point: other])
            let shown = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
            XCTAssertEqual(shown.command.changedBlocks, 2)
            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            let prepared = try XCTUnwrap(editing.presentedPreview?.edit, editing.previewDetail)
            editing.apply()
            await editing.waitForAction()
            let column = try await editing.document.column(point.column)
            for position in [point, other] {
                XCTAssertEqual(
                    column?.sections[0]?.state(position.x, position.y, position.z),
                    hint.pattern?.state(at: position, in: hint.selection))
            }
            XCTAssertEqual(column?.blockEntities.filter { $0.data["id"]?.text == "minecraft:bed" }.count, identifier.contains("_bed") ? 2 : 0)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, initialHistory.entries.count + 1)
            XCTAssertEqual(history.entries.last?.commandID, prepared.command.identifier)
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(point.column)
            for position in [point, other] { XCTAssertEqual(undone?.sections[0]?.state(position.x, position.y, position.z), .air) }
            editing.redo()
            await editing.waitForAction()
            let redone = try await editing.document.column(point.column)
            XCTAssertEqual(redone?.blockEntities, column?.blockEntities)
            editing.undo()
            await editing.waitForAction()
        }
        await fixture.session.shutdown()
    }

    func testPairedBrushCanPassOverItsCompanionCellWithoutRejectingTheStroke() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 9, y: 1, z: 2)
        let wall = BlockPosition(x: 8, y: 2, z: 2)
        _ = try await editing.document.fill(BlockSelection(wall, wall), with: try BlockCatalog.resolve("stone"), id: UUID())
        let soil = point + SIMD3(0, -1, 0)
        _ = try await editing.document.fill(BlockSelection(soil, soil), with: BlockCatalog.resolve("dirt"), id: UUID())
        await editing.refreshStatus()
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.setApplyImmediately(false)
        let first = AsyncTestCheckpoint(fixture.ray(9.5))
        for identifier in ["acacia_door[facing=north]", "sunflower", "red_bed[facing=east]"] {
            let vertical = !identifier.contains("_bed")
            let other = point + (vertical ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0))
            let second = AsyncTestCheckpoint(vertical ? BlockRay(origin: SIMD3(12, 2.5, 2.5), direction: SIMD3(-1, 0, 0)) : fixture.ray(10.5))
            editing.chooseMaterial(identifier)
            editing.beginStroke(first.value)
            await editing.waitForStroke()
            editing.sampleStroke(second.value)
            await editing.waitForStroke()
            editing.releaseStroke()
            await editing.waitForStroke()
            await editing.previewWork.wait()
            let edit = AsyncTestCheckpoint(try XCTUnwrap(editing.preview?.validatedEdits().first, editing.statusModel.actionError ?? editing.previewDetail))
            XCTAssertEqual(edit.value.cells, [point, other])
            XCTAssertEqual(edit.value.pairedPlacement, [point: other])
            let before = editing.statusModel.history.cursor
            editing.apply()
            await editing.waitForAction()
            XCTAssertEqual(editing.statusModel.history.cursor, before + 1, editing.statusModel.message)
            let value = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, other)))
            XCTAssertEqual(value.value.state(.zero)?.name, "minecraft:" + identifier.split(separator: "[")[0])
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(point, other)))
            XCTAssertTrue(undone.value.palette.allSatisfy(\.isAir))
        }
        await fixture.session.shutdown()
    }

    func testOccupiedUpperHalfRefusesImmediatePaintWithoutAddingHistory() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let point = BlockPosition(x: 6, y: 1, z: 5)
        let upper = point + SIMD3(0, 1, 0)
        _ = try await editing.document.fill(BlockSelection(upper, upper), with: try BlockCatalog.resolve("stone"), id: UUID())
        await editing.refreshStatus()
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.brushModel.applyImmediately = true
        let ray = BlockRay(origin: SIMD3(8, 1.5, 5.5), direction: SIMD3(-1, 0, 0))
        for identifier in ["oak_door", "sunflower"] {
            editing.chooseMaterial(identifier)
            editing.hoverBrush(at: point, surface: .init(normal: .east, heading: .west))
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            XCTAssertNil(editing.presentedPreview?.edit)
            XCTAssertTrue(editing.previewDetail.contains("empty cell"), editing.previewDetail)
            XCTAssertNotNil(editing.placement.hint)
            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.waitForAction()
            let column = try await editing.document.column(point.column)
            let history = await editing.document.history()
            XCTAssertEqual(column?.sections[0]?.state(point.x, point.y, point.z), .air)
            XCTAssertEqual(column?.sections[0]?.state(upper.x, upper.y, upper.z).name, "minecraft:stone")
            XCTAssertEqual(history.entries.count, 1)
            XCTAssertFalse(editing.statusModel.message.isEmpty)
            editing.cancel()
            await editing.previewWork.wait()
        }
        await fixture.session.shutdown()
    }

    func testLeafPaintHoverStrokeApplyAndOneUndoShareManualDefaults() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = try Data(contentsOf: fixture.file)
        editing.choosePointerTool(.paint)
        editing.brushModel.applyImmediately = false
        let ray = fixture.ray(9.5)
        for (identifier, mixture, place) in [
            ("oak_leaves", "", true),
            ("cherry_leaves", "", false),
            ("mangrove_leaves[persistent=false,distance=2,waterlogged=true]", "", true),
            ("stone", "2 * oak_leaves; 1 * cherry_leaves[persistent=false,distance=3]", true),
        ] {
            editing.chooseMaterial(identifier)
            editing.materialModel.mixture = mixture
            editing.brushModel.placeBlocks = place
            let point = BlockPosition(x: 9, y: place ? 1 : 0, z: 2)
            let before = try await editing.document.column(point.column)
            let original = try XCTUnwrap(before?.sections[0]?.state(point.x, point.y, point.z))
            editing.hoverBrush(at: point, surface: .init(normal: .up))
            await editing.brushHoverWork.wait()
            await editing.previewWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint?.validatedEdits().first)
            if !mixture.isEmpty, let entries = hint.pattern?.entries {
                XCTAssertEqual(entries.map { $0.state.properties["persistent"] }, ["true", "false"])
                XCTAssertEqual(entries.last?.state.properties["distance"], "3")
                XCTAssertEqual(entries.map(\.weight), [2, 1])
            } else {
                XCTAssertEqual(hint.state.properties["persistent"], identifier.contains("false") ? "false" : "true")
            }
            let expected = hint.pattern?.state(at: point, in: hint.selection) ?? hint.state
            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.previewWork.wait()
            let preview = try XCTUnwrap(editing.preview?.validatedEdits().first)
            XCTAssertEqual(preview.pattern?.state(at: point, in: preview.selection) ?? preview.state, expected)
            let unmodified = try await editing.document.column(point.column)
            XCTAssertEqual(unmodified?.sections[0]?.state(point.x, point.y, point.z), original)
            XCTAssertNotNil(editing.presentedPreview?.edit)
            editing.apply()
            await editing.waitForAction()
            let applied = try await editing.document.column(point.column)
            XCTAssertEqual(applied?.sections[0]?.state(point.x, point.y, point.z), expected)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            editing.undo()
            await editing.waitForAction()
            let undone = try await editing.document.column(point.column)
            XCTAssertEqual(undone?.sections[0]?.state(point.x, point.y, point.z), original)
            editing.redo()
            await editing.waitForAction()
            let redone = try await editing.document.column(point.column)
            XCTAssertEqual(redone?.sections[0]?.state(point.x, point.y, point.z), expected)
            editing.undo()
            await editing.waitForAction()
        }
        editing.materialModel.mixture = ""
        editing.materialModel.blockIdentifier = "oak_leaves"
        let point = BlockPosition(x: 9, y: 1, z: 2)
        editing.select(BlockSelection(point, point))
        editing.propose(erase: false)
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.state.properties["persistent"], "false")
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await fixture.session.shutdown()
    }

    func testWallPlacementUsesTheSameStateInHoverPaintAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        let support = BlockPosition(x: 5, y: 1, z: 5)
        _ = try await editing.document.fill(BlockSelection(support, support), with: BlockCatalog.resolve("stone"), id: UUID())
        await editing.refreshStatus()
        editing.setApplyImmediately(true)
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        let ray = BlockRay(origin: SIMD3(8, 1.5, 5.5), direction: SIMD3(-1, 0, 0))
        let point = BlockPosition(x: 6, y: 1, z: 5)
        for (chosen, placed, facing) in [
            ("amethyst_cluster", "amethyst_cluster", "east"), ("torch", "wall_torch", "east"), ("redstone_torch", "redstone_wall_torch", "east"),
            ("soul_torch", "soul_wall_torch", "east"), ("hopper", "hopper", "west"), ("observer", "observer", "west"), ("dispenser", "dispenser", "east"),
        ] {
            session.choosePalette("minecraft:" + chosen, kind: .block)
            await session.palettePlacement.wait()
            XCTAssertEqual(editing.materialModel.blockIdentifier, "minecraft:" + chosen)
            session.inspection.update(ray, entities: false, placing: true)
            await session.inspection.waitUntilIdle()
            await editing.brushHoverWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint)
            let ghost = try XCTUnwrap(hint.validatedEdits().first)
            XCTAssertEqual(ghost.state.name, "minecraft:" + placed)
            XCTAssertEqual(ghost.state.properties["facing"], facing)
            editing.beginStroke(ray)
            editing.releaseStroke(ray)
            await editing.waitForStroke()
            await editing.waitForAction()
            let loaded = try await editing.document.column(point.column)
            let column = try XCTUnwrap(loaded)
            XCTAssertEqual(column.sections[0]?.state(point.x, point.y, point.z), ghost.state)
            editing.undo()
            await editing.waitForAction()
            let reloaded = try await editing.document.column(point.column)
            let restored = try XCTUnwrap(reloaded)
            XCTAssertEqual(restored.sections[0]?.state(point.x, point.y, point.z), .air)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testOneStrokeAcrossTwoWallsKeepsBothOrientationsAndOneUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.setApplyImmediately(true)
        editing.choosePointerTool(.paint)
        editing.brushModel.placeBlocks = true
        editing.chooseMaterial("minecraft:amethyst_cluster")
        let east = BlockRay(origin: SIMD3(8, 1.5, 5.5), direction: SIMD3(-1, 0, 0))
        let north = BlockRay(origin: SIMD3(5.5, 1.5, 3), direction: SIMD3(0, 0, 1))
        editing.beginStroke(east)
        await editing.waitForStroke()
        editing.sampleStroke(north)
        await editing.waitForStroke()
        editing.releaseStroke()
        await editing.waitForAction()
        let address = ColumnAddress(x: 0, z: 0)
        let loaded = try await editing.document.column(address)
        let column = try XCTUnwrap(loaded)
        XCTAssertEqual(column.sections[0]?.state(6, 1, 5).properties["facing"], "east")
        XCTAssertEqual(column.sections[0]?.state(5, 1, 4).properties["facing"], "north")
        editing.undo()
        await editing.waitForAction()
        let reloaded = try await editing.document.column(address)
        let restored = try XCTUnwrap(reloaded)
        XCTAssertEqual(restored.sections[0]?.state(6, 1, 5), .air)
        XCTAssertEqual(restored.sections[0]?.state(5, 1, 4), .air)
        await fixture.session.shutdown()
    }
}
