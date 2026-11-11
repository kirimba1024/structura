import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class FillScopeTests: XCTestCase {
    func testLeavingAdvancedFillCannotSilentlyCropCopyAnalysisOrIsolation() async throws {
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
            XCTAssertEqual(editing.selectionModel.shape, .box)
            XCTAssertEqual(editing.selectionModel.thickness, 1)
            editing.copy()
            await editing.waitForAction()
            let value = try XCTUnwrap(editing.clipboard)
            for y in 0..<3 {
                for z in 0..<3 {
                    for x in 0..<3 {
                        XCTAssertEqual(value.state(.init(x: x, y: y, z: z))?.name, "minecraft:gold_block")
                    }
                }
            }
            editing.analyzeSelection()
            await editing.waitForDataChange()
            XCTAssertEqual(editing.currentAnalysis?.analysis.structure.occupiedCells, 27)
        }
        root.choosePointerTool(.select)
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        let value = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        XCTAssertEqual(value.size, SIMD3(repeating: 3))
        for y in 0..<3 {
            for z in 0..<3 {
                for x in 0..<3 {
                    XCTAssertEqual(value.state(.init(x: x, y: y, z: z))?.name, "minecraft:gold_block")
                }
            }
        }
        let unchanged = await editing.document.revision
        XCTAssertEqual(unchanged, revision)
        XCTAssertEqual(try Data(contentsOf: scenario.fixture.file), bytes)
        await root.shutdown()
    }
}
