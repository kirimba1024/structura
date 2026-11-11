import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class DoubleChestPreviewTests: XCTestCase {
    func testPaintPreviewIncludesBothHalvesAndApplyUndoPreserveTheOldContainer() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 6, y: 1, z: 5)
        let partner = BlockPosition(x: 5, y: 1, z: 5)
        let original = try await editing.document.column(point.column)
        let contents = try XCTUnwrap(original?.blockEntities.first { $0.position == partner })
        session.startSelecting()
        editing.clear()
        session.choosePointerTool(.paint)
        editing.materialModel.blockIdentifier = "chest[facing=north]"
        editing.brushModel.placeBlocks = true
        editing.setApplyImmediately(false)
        let ray = BlockRay(origin: SIMD3(6.5, 5, 5.5), direction: SIMD3(0, -1, 0))
        editing.beginStroke(ray)
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.previewWork.wait()
        let shown = try XCTUnwrap(editing.presentedPreview)
        let render = try XCTUnwrap(session.renderer?.resolvePreview(shown.render))
        let slots = UnsafeBufferPointer(start: render.mask.buffer.contents().assumingMemoryBound(to: SIMD4<Int32>.self), count: Int(render.mask.count))
        let masked = Set(slots.filter { $0.w != 0 }.map { render.mask.origin + SIMD3(Int($0.x), Int($0.y), Int($0.z)) })
        XCTAssertTrue(masked.contains(partner), "The original single chest must be masked by its prepared half")
        let inspection = try XCTUnwrap(shown.inspection)
        XCTAssertEqual(inspection.state(.zero)?.properties["type"], "right")
        let untouched = try await editing.document.column(point.column)
        XCTAssertEqual(untouched?.blockEntities.first { $0.position == partner }, contents)
        XCTAssertEqual(untouched?.sections[0]?.state(6, 1, 5), .air)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        editing.apply()
        await editing.waitForAction()
        let applied = try await editing.document.column(point.column)
        XCTAssertEqual(applied?.sections[0]?.state(5, 1, 5).properties["type"], "left")
        XCTAssertEqual(applied?.sections[0]?.state(6, 1, 5).properties["type"], "right")
        XCTAssertEqual(applied?.blockEntities.first { $0.position == partner }, contents)
        XCTAssertEqual(editing.statusModel.history.worldActions, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(6, 1, 5), .air)
        XCTAssertEqual(restored?.blockEntities.first { $0.position == partner }, contents)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }
}
