import Editing
import Document
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class SurfacePlacementWorkflowTests: XCTestCase {
    func testWallPlacementUsesTheSameStateInHoverPaintAndUndo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        editing.choosePointerTool(.paint); editing.brushModel.placeBlocks = true
        let ray = BlockRay(origin: SIMD3(8,1.5,5.5),direction: SIMD3(-1,0,0))
        let point = BlockPosition(x: 6,y: 1,z: 5)
        for (chosen,placed,facing) in [("amethyst_cluster","amethyst_cluster","east"),("torch","wall_torch","east"),("redstone_torch","redstone_wall_torch","east"),("soul_torch","soul_wall_torch","east"),("hopper","hopper","west"),("observer","observer","west"),("dispenser","dispenser","east")] {
            session.choosePalette("minecraft:"+chosen,kind: .block)
            await session.palettePlacement.wait()
            XCTAssertEqual(editing.materialModel.blockIdentifier,"minecraft:"+chosen)
            session.inspection.update(ray,entities: false,placing: true)
            await session.inspection.waitUntilIdle(); await editing.brushHoverWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint)
            let ghost = try XCTUnwrap(hint.validatedEdits().first)
            XCTAssertEqual(ghost.state.name,"minecraft:"+placed)
            XCTAssertEqual(ghost.state.properties["facing"],facing)
            editing.beginStroke(ray); editing.releaseStroke(ray)
            await editing.waitForStroke(); await editing.waitForAction()
            let loaded = try await editing.document.column(point.column)
            let column = try XCTUnwrap(loaded)
            XCTAssertEqual(column.sections[0]?.state(point.x,point.y,point.z),ghost.state)
            editing.undo(); await editing.waitForAction()
            let reloaded = try await editing.document.column(point.column)
            let restored = try XCTUnwrap(reloaded)
            XCTAssertEqual(restored.sections[0]?.state(point.x,point.y,point.z),.air)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file),source)
        await session.shutdown()
    }

    func testOneStrokeAcrossTwoWallsKeepsBothOrientationsAndOneUndo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choosePointerTool(.paint); editing.brushModel.placeBlocks = true
        editing.chooseMaterial("minecraft:amethyst_cluster")
        let east = BlockRay(origin: SIMD3(8,1.5,5.5),direction: SIMD3(-1,0,0))
        let north = BlockRay(origin: SIMD3(5.5,1.5,3),direction: SIMD3(0,0,1))
        editing.beginStroke(east); await editing.waitForStroke()
        editing.sampleStroke(north); await editing.waitForStroke(); editing.releaseStroke()
        await editing.waitForAction()
        let address = ColumnAddress(x: 0,z: 0)
        let loaded = try await editing.document.column(address)
        let column = try XCTUnwrap(loaded)
        XCTAssertEqual(column.sections[0]?.state(6,1,5).properties["facing"],"east")
        XCTAssertEqual(column.sections[0]?.state(5,1,4).properties["facing"],"north")
        editing.undo(); await editing.waitForAction()
        let reloaded = try await editing.document.column(address)
        let restored = try XCTUnwrap(reloaded)
        XCTAssertEqual(restored.sections[0]?.state(6,1,5),.air)
        XCTAssertEqual(restored.sections[0]?.state(5,1,4),.air)
        await fixture.session.shutdown()
    }
}
