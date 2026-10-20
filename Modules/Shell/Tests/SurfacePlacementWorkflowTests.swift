import Editing
import Document
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class SurfacePlacementWorkflowTests: XCTestCase {
    func testLeafPaintHoverStrokeApplyAndOneUndoShareManualDefaults() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let source = try Data(contentsOf: fixture.file)
        editing.choosePointerTool(.paint); editing.brushModel.applyImmediately = false
        let ray = fixture.ray(9.5)
        for (identifier,mixture,place) in [
            ("oak_leaves","",true),
            ("cherry_leaves","",false),
            ("mangrove_leaves[persistent=false,distance=2,waterlogged=true]","",true),
            ("stone","2 * oak_leaves; 1 * cherry_leaves[persistent=false,distance=3]",true)
        ] {
            editing.chooseMaterial(identifier)
            editing.materialModel.mixture = mixture
            editing.brushModel.placeBlocks = place
            let point = BlockPosition(x: 9,y: place ? 1 : 0,z: 2)
            let before = try await editing.document.column(point.column)
            let original = try XCTUnwrap(before?.sections[0]?.state(point.x,point.y,point.z))
            editing.hoverBrush(at: point,surface: .init(normal: .up))
            await editing.brushHoverWork.wait(); await editing.previewWork.wait()
            let hint = try XCTUnwrap(editing.placement.hint?.validatedEdits().first)
            if let entries = hint.pattern?.entries {
                XCTAssertEqual(entries.map { $0.state.properties["persistent"] },["true","false"])
                XCTAssertEqual(entries.last?.state.properties["distance"],"3")
                XCTAssertEqual(entries.map(\.weight),[2,1])
            } else {
                XCTAssertEqual(hint.state.properties["persistent"],identifier.contains("false") ? "false" : "true")
            }
            let expected = hint.pattern?.state(at: point,in: hint.selection) ?? hint.state
            editing.beginStroke(ray); editing.releaseStroke(ray)
            await editing.waitForStroke(); await editing.previewWork.wait()
            let preview = try XCTUnwrap(editing.preview?.validatedEdits().first)
            XCTAssertEqual(preview.pattern?.state(at: point,in: preview.selection) ?? preview.state,expected)
            let unmodified = try await editing.document.column(point.column)
            XCTAssertEqual(unmodified?.sections[0]?.state(point.x,point.y,point.z),original)
            XCTAssertNotNil(editing.presentedPreview?.edit)
            editing.apply(); await editing.waitForAction()
            let applied = try await editing.document.column(point.column)
            XCTAssertEqual(applied?.sections[0]?.state(point.x,point.y,point.z),expected)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count,1)
            editing.undo(); await editing.waitForAction()
            let undone = try await editing.document.column(point.column)
            XCTAssertEqual(undone?.sections[0]?.state(point.x,point.y,point.z),original)
            editing.redo(); await editing.waitForAction()
            let redone = try await editing.document.column(point.column)
            XCTAssertEqual(redone?.sections[0]?.state(point.x,point.y,point.z),expected)
            editing.undo(); await editing.waitForAction()
        }
        editing.materialModel.mixture = ""
        editing.materialModel.blockIdentifier = "oak_leaves"
        let point = BlockPosition(x: 9,y: 1,z: 2)
        editing.select(BlockSelection(point,point)); editing.propose(erase: false)
        XCTAssertEqual(try editing.preview?.validatedEdits().first?.state.properties["persistent"],"false")
        XCTAssertEqual(try Data(contentsOf: fixture.file),source)
        await fixture.session.shutdown()
    }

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
