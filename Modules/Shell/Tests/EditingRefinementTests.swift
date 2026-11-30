import Editing
import MapsCore
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class EditingRefinementTests: XCTestCase {
    func testCopyRestoresSparseSelectionWithoutChangingTheDocumentOrClipboard() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bounds = BlockSelection(.init(x: 2, y: 0, z: 2), .init(x: 6, y: 2, z: 6))
        editing.select(bounds)
        editing.selectionModel.shape = .ellipsoid
        editing.selectionModel.thickness = 2
        let request = try XCTUnwrap(editing.selectionRequest)
        editing.copy()
        await editing.waitForAction()
        let clipboard = try XCTUnwrap(editing.clipboard)
        let before = await editing.document.status()
        fixture.session.clearSelection()
        XCTAssertNil(editing.selection)
        XCTAssertTrue(editing.canRestoreCopiedSelection)
        editing.restoreCopiedSelection()
        XCTAssertEqual(editing.selectionRequest, request)
        XCTAssertEqual(editing.clipboard?.indices, clipboard.indices)
        let after = await editing.document.status()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.isDirty, before.isDirty)
        editing.retainClipboard(clipboard)
        XCTAssertFalse(editing.canRestoreCopiedSelection)
        await fixture.session.shutdown()
    }

    func testRectangularMoveUsesBoundsAndSparseMoveKeepsItsExactMask() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let bounds = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 2, z: 3))
        editing.select(bounds)
        let original = try await editing.document.readSelection(bounds)
        editing.copy(.move)
        await editing.waitForAction()
        XCTAssertNil(editing.preview?.placement?.source?.cells)
        let target = BlockPosition(x: 8, y: 0, z: 1)
        XCTAssertTrue(editing.movePreview(to: target))
        editing.apply()
        await editing.waitForAction()
        let moved = try await editing.document.readSelection(original.selection(at: target))
        XCTAssertEqual(moved.indices.map { moved.palette[Int($0)] }, original.indices.map { original.palette[Int($0)] })
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.readSelection(bounds)
        XCTAssertEqual(restored.indices.map { restored.palette[Int($0)] }, original.indices.map { original.palette[Int($0)] })
        editing.select(bounds)
        editing.selectionModel.shape = .ellipsoid
        editing.copy(.move)
        await editing.waitForAction()
        let sparse = try XCTUnwrap(editing.preview?.placement)
        XCTAssertEqual(sparse.source?.cells, sparse.clipboard.positions(at: bounds.lower))
        XCTAssertLessThan(try XCTUnwrap(sparse.source?.cells).count, bounds.volume)
        await fixture.session.shutdown()
    }

    func testImmediatePasteDoesNotWaitForAnUnfinishedCursorHint() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.init(x: 5, y: 1, z: 5), .init(x: 5, y: 1, z: 5)))
        editing.copy()
        await editing.waitForAction()
        editing.paste(stamping: true)
        editing.brushModel.applyImmediately = true
        let started = expectation(description: "Preview worker held")
        let applied = expectation(description: "Paste applied before hint finished")
        let gate = DispatchSemaphore(value: 0)
        let hold = Task {
            try await editing.previewPool.run {
                started.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let destination = BlockPosition(x: 10, y: 1, z: 5)
        let edit = try XCTUnwrap(editing.placement.stamp).edit(at: destination, blocks: true, creatures: true)
        editing.placement.hint = .edit(edit, label: "Paste")
        try editing.stamp(at: destination)
        let completion = Task {
            await editing.waitForAction()
            applied.fulfill()
        }
        await fulfillment(of: [applied], timeout: 5)
        gate.signal()
        try await hold.value
        await completion.value
        let column = try await editing.document.column(destination.column)
        let object = try XCTUnwrap(column?.blockEntities.first { $0.position == destination })
        XCTAssertEqual(object.data["CustomChest"], .long(99))
        XCTAssertEqual(object.data["Items"], .list(type: 10, []))
        XCTAssertNil(editing.preview)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(destination.column)
        XCTAssertFalse(undone?.blockEntities.contains { $0.position == destination } == true)
        await fixture.session.shutdown()
    }

    func testBrushSizeOnePaintsOneCellForEveryShapeAndAxis() throws {
        let model = EditingBrushModel()
        let point = BlockPosition(x: 8, y: 64, z: 8)
        XCTAssertEqual(model.brushWidth, 1)
        for shape in BrushShape.allCases {
            for axis in BlockAxis.allCases {
                model.brushWidth = 1
                let settings = BrushSettings(radius: model.brushRadius, shape: shape, axis: axis, height: model.brushHeight)
                XCTAssertEqual(settings.offsets, [.zero])
                var stroke = BrushStroke(settings: settings)
                try stroke.append(point)
                XCTAssertEqual(stroke.cells, [point])
                XCTAssertEqual(stroke.bounds, BlockSelection(point, point))
                XCTAssertEqual(BrushFootprint.lines(settings).count, 24)
                model.brushWidth = 3
                let larger = BrushSettings(radius: model.brushRadius, shape: shape, axis: axis, height: model.brushHeight)
                XCTAssertGreaterThan(larger.offsets.count, 1)
            }
        }
    }
}
