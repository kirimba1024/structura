import Editing
import Formats
import Meshing
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EvenBrushWorkflowTests: XCTestCase {
    func testPreviewPaintAndEraseUseTheSameEightCellsAcrossTheChunkSeam() async throws {
        try await verifyPaintAndErase(immediate: false)
    }

    func testImmediatePaintAndEraseKeepTheExactEvenWidthThroughHistoryAndSave() async throws {
        try await verifyPaintAndErase(immediate: true)
    }

    func testTerrainWidthTwoChangesFourColumnsAndKeepsOneHistoryStep() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let source = BlockClipboard(
            dataVersion: 3955, size: fixture.value.size,
            palette: [.air, .init(name: "minecraft:stone", properties: [:])],
            indices: (0..<2048).map { $0 < 768 ? 1 : 0 }, objects: [])
        try StructureFormat.write(source, to: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        fixture.session.choosePointerTool(.paint, terrain: true)
        editing.brushModel.brushWidth = 2
        editing.brushModel.terrainShape = .disk
        editing.brushModel.brushOperation = .lower
        editing.brushModel.terrainAmount = 1
        editing.brushModel.moveWithTerrain = false
        editing.setApplyImmediately(false)
        var ray = BlockRay(origin: SIMD3(16.5, 7, 4.5), direction: SIMD3(0, -1, 0), terrain: true)
        ray.terrainCatalog = editing.exportMaterials?.blockCatalog
        editing.beginStroke(ray)
        await editing.waitForStroke()
        XCTAssertEqual(editing.strokeOutline?.columns, 4)
        editing.releaseStroke()
        await finish(editing, immediate: false)
        let changed = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        XCTAssertEqual(occupied(changed), 764)
        for x in [15, 16] {
            for z in [3, 4] {
                XCTAssertEqual(changed.state(.init(x: x, y: 2, z: z)), .air)
                XCTAssertEqual(changed.state(.init(x: x, y: 1, z: z))?.name, "minecraft:stone")
            }
        }
        XCTAssertEqual(changed.state(.init(x: 14, y: 2, z: 4))?.name, "minecraft:stone")
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        XCTAssertEqual(occupied(restored), 768)
        await fixture.session.shutdown()
    }

    private func verifyPaintAndErase(immediate: Bool) async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let source = BlockClipboard(
            dataVersion: 3955, size: fixture.value.size, palette: [.air], indices: [UInt32](repeating: 0, count: 2048), objects: [])
        try StructureFormat.write(source, to: fixture.file)
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        fixture.session.choosePointerTool(.paint)
        editing.chooseMaterial("minecraft:stone")
        editing.brushModel.brushWidth = 2
        editing.brushModel.brushShape = .sphere
        editing.brushModel.planeY = 4
        editing.setApplyImmediately(immediate)
        let ray = BlockRay(origin: SIMD3(16.5, 7, 4.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        await editing.waitForStroke()
        editing.releaseStroke()
        await finish(editing, immediate: immediate)
        let painted = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        XCTAssertEqual(occupied(painted), 8)
        for x in [15, 16] {
            for y in [3, 4] {
                for z in [3, 4] { XCTAssertEqual(painted.state(.init(x: x, y: y, z: z))?.name, "minecraft:stone") }
            }
        }
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        XCTAssertEqual(occupied(undone), 0)
        editing.redo()
        await editing.waitForAction()
        fixture.session.choosePointerTool(.erase)
        XCTAssertEqual(editing.brushModel.brushWidth, 2)
        editing.beginStroke(ray)
        await editing.waitForStroke()
        editing.releaseStroke()
        await finish(editing, immediate: immediate)
        let erased = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        XCTAssertEqual(occupied(erased), 0)
        editing.undo()
        await editing.waitForAction()
        let undoErase = try await editing.document.copy(source.selection(at: .zero), id: UUID())
        XCTAssertEqual(occupied(undoErase), 8)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        _ = try await editing.document.save()
        let saved = try StructureSource(file: fixture.file).clipboard
        XCTAssertEqual(saved.size, source.size)
        XCTAssertEqual(occupied(saved), 0)
        await fixture.session.shutdown()
    }

    private func finish(_ editing: EditingSession, immediate: Bool) async {
        await editing.waitForAction()
        await editing.previewWork.wait()
        if !immediate {
            XCTAssertNotNil(editing.preview, editing.statusModel.message)
            XCTAssertNil(editing.previewFailure, editing.previewDetail)
            editing.apply()
            await editing.waitForAction()
        }
        XCTAssertNil(editing.preview, editing.statusModel.message)
    }

    private func occupied(_ value: BlockClipboard) -> Int {
        value.indices.filter { $0 != BlockClipboard.omitted && !value.palette[Int($0)].isAir }.count
    }
}
