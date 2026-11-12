import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class FillScopeTests: XCTestCase {
    func testClosingReplacementKeepsExplicitSelectionGeometryForCopyAnalysisAndIsolation() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let root = scenario.fixture.session
        let editing = try XCTUnwrap(root.editing)
        editing.select(scenario.b)
        let bytes = try Data(contentsOf: scenario.fixture.file)
        let revision = await editing.document.revision
        for search in [false, true] {
            root.openReplacement()
            editing.selectionModel.shape = .floor
            editing.selectionModel.thickness = 2
            if search { root.openSearch() } else { root.closeTools() }
            XCTAssertEqual(editing.selectionModel.shape, .floor)
            XCTAssertEqual(editing.selectionModel.thickness, 2)
            editing.copy()
            await editing.waitForAction()
            let value = try XCTUnwrap(editing.clipboard)
            for y in 0..<3 {
                for z in 0..<3 {
                    for x in 0..<3 {
                        XCTAssertEqual(value.state(.init(x: x, y: y, z: z))?.name, y < 2 ? "minecraft:gold_block" : nil)
                    }
                }
            }
            editing.analyzeSelection()
            await editing.waitForDataChange()
            XCTAssertEqual(editing.currentAnalysis?.analysis.structure.occupiedCells, 18)
        }
        root.choosePointerTool(.select)
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.size, SIMD3(repeating: 8))
        var occupied = 0
        for y in 0..<value.size.y {
            for z in 0..<value.size.z {
                for x in 0..<value.size.x {
                    if let state = value.state(.init(x: x, y: y, z: z)), !state.isAir {
                        XCTAssertEqual(state.name, "minecraft:gold_block")
                        occupied += 1
                    }
                }
            }
        }
        XCTAssertEqual(occupied, 18)
        let unchanged = await editing.document.revision
        XCTAssertEqual(unchanged, revision)
        XCTAssertEqual(try Data(contentsOf: scenario.fixture.file), bytes)
        await root.shutdown()
    }
}
