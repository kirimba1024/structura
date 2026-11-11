import Document
import Editing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PaintContentWorkflowTests: XCTestCase {
    func testIsolateTransfersCurrentContentToParentPaintAndSwitchesMaterialDirectly() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let original = try XCTUnwrap(session.editing)
        let bytes = try Data(contentsOf: fixture.file)
        let source = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 1, y: 0, z: 1))
        let before = try await original.document.readSelection(source)
        session.setApplyImmediately(true)
        original.select(source)
        await original.waitForSelection()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let local = try XCTUnwrap(child.editing)
        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        local.perform { document, id in try await document.fill(.init(.zero, .zero), with: gold, id: id) }
        await local.waitForAction()
        try await session.workshop.placeInDocument()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertTrue(original.isStamping)
        XCTAssertNil(original.preview)
        XCTAssertEqual(original.paintClipboard?.state(.zero), gold)
        XCTAssertEqual(original.paintClipboard?.size, SIMD3(8, 8, 8))
        XCTAssertTrue(session.canChoosePalette)
        XCTAssertFalse(EditorCommand.cancel.enabled(in: session))
        for x in [10.5, 12.5] {
            let ray = fixture.ray(x)
            XCTAssertTrue(original.beginStructureStroke(ray))
            original.releaseStructureStroke(ray)
            await original.placement.waitForStamping()
            await original.waitForAction()
            XCTAssertNil(original.preview)
            XCTAssertTrue(original.isStamping)
        }
        session.choosePalette("minecraft:stone", kind: .block)
        await session.palettePlacement.wait()
        XCTAssertNil(original.paintClipboard)
        XCTAssertTrue(session.canBrushScene)
        let ray = fixture.ray(14.5)
        original.beginStroke(ray)
        original.releaseStroke(ray)
        await original.waitForStroke()
        await original.waitForAction()
        let loaded = try await original.document.column(.init(x: 0, z: 0))
        let column = try XCTUnwrap(loaded)
        let stamped = try await original.document.readSelection(.init(.init(x: 6, y: 1, z: -2), .init(x: 8, y: 1, z: -2)))
        XCTAssertEqual(stamped.state(.zero), gold)
        XCTAssertEqual(stamped.state(.init(x: 2, y: 0, z: 0)), gold)
        XCTAssertEqual(column.sections[0]?.state(14, 1, 2).name, "minecraft:stone")
        let history = await original.document.history()
        XCTAssertEqual(history.entries.count, 3)
        let unchanged = try await original.document.readSelection(source)
        XCTAssertEqual(unchanged.state(.zero), before.state(.zero))
        XCTAssertEqual(unchanged.objects, before.objects)
        XCTAssertEqual(unchanged.entities, before.entities)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testDirectToolOrMaterialChoiceCancelsTheGestureAndReturningToPaintKeepsItsContent() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [glass], indices: [0], objects: [])
        let before = await editing.document.snapshot().stateDigest
        for immediate in [false, true] {
            session.setApplyImmediately(immediate)
            for tool in [PointerTool.select, .erase] {
                editing.retainClipboard(value)
                session.pasteClipboard()
                let ray = fixture.ray(10.5)
                XCTAssertTrue(editing.beginStructureStroke(ray))
                await editing.placement.waitForStamping()
                session.choosePointerTool(tool)
                editing.releaseStructureStroke(ray)
                await editing.placement.waitForStamping()
                XCTAssertFalse(editing.isStamping)
                try assertClipboard(editing.paintClipboard, value)
                session.choosePointerTool(.paint)
                XCTAssertTrue(editing.isStamping)
                XCTAssertTrue(editing.canPaintStructure)
            }
            XCTAssertTrue(editing.beginStructureStroke(fixture.ray(12.5)))
            await editing.placement.waitForStamping()
            session.choosePalette("minecraft:stone", kind: .block)
            await session.palettePlacement.wait()
            editing.releaseStructureStroke(fixture.ray(12.5))
            await editing.placement.waitForStamping()
            await editing.waitForAction()
            XCTAssertNil(editing.paintClipboard)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(session.canBrushScene)
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(after, before)
            let history = await editing.document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
        await session.shutdown()
    }

    func testCopyingAnotherSelectionKeepsThePaintContentAndItsPrecisionAnchor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [glass], indices: [0, 0], objects: [])
        let anchor = BlockPosition(x: 1, y: 0, z: 0)
        try session.placeCopy(value, blocks: true, creatures: true, anchor: anchor)
        session.choosePointerTool(.select)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 1, y: 0, z: 1)))
        session.copySelection()
        await editing.waitForAction()
        XCTAssertEqual(editing.clipboard?.state(.zero)?.name, "minecraft:stone")
        session.choosePointerTool(.paint)
        try assertClipboard(editing.paintClipboard, value)
        XCTAssertEqual(editing.placementAnchor, anchor)
        editing.setPlacementCoordinate(.x, to: 12)
        try assertClipboard(editing.preview?.placement?.clipboard, value)
        XCTAssertEqual(editing.preview?.placement?.origin.x, 12)
        XCTAssertEqual(editing.placementAnchor, anchor)
        editing.cancel()
        try assertClipboard(editing.paintClipboard, value)
        XCTAssertTrue(editing.canPaintStructure)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    private func assertClipboard(_ actual: BlockClipboard?, _ expected: BlockClipboard, file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try XCTUnwrap(actual, file: file, line: line)
        XCTAssertEqual(actual.dataVersion, expected.dataVersion, file: file, line: line)
        XCTAssertEqual(actual.size, expected.size, file: file, line: line)
        XCTAssertEqual(actual.palette, expected.palette, file: file, line: line)
        XCTAssertEqual(actual.indices, expected.indices, file: file, line: line)
        XCTAssertEqual(actual.objects, expected.objects, file: file, line: line)
        XCTAssertEqual(actual.entities, expected.entities, file: file, line: line)
        XCTAssertEqual(actual.anchorScope, expected.anchorScope, file: file, line: line)
    }
}
