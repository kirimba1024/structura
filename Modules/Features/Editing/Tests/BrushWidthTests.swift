import Assets
import Document
import Editing
import Foundation
import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class BrushWidthTests: XCTestCase {
    func testLargeBrushKeepsTheOutlineAndAppliesTheExactStrokeWithOneUndo() async throws {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices.replaceSubrange((15 * 256)..<4096, with: repeatElement(1, count: 256))
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        let ground = SectionPage(y: 0, palette: [.air, stone], indices: indices)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/large-brush")) { address in
            DocumentSource(
                column: ChunkColumn(address: address, dataVersion: 3955, sections: [0: ground], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let editing = EditingSession(document: document, showPreview: { $0.map { PreparedPreview(origin: $0.origin) } }) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        editing.choosePointerTool(.paint)
        editing.setApplyImmediately(false)
        editing.brushModel.brushWidth = 33
        editing.brushModel.brushShape = .box
        editing.materialModel.blockIdentifier = gold.name
        func ray(_ x: Double) -> BlockRay { BlockRay(origin: SIMD3(x + 0.5, 24, 0.5), direction: SIMD3(0, -1, 0)) }

        editing.beginStroke(ray(16))
        editing.sampleStroke(ray(145))
        editing.releaseStroke()
        await editing.waitForStroke()
        await editing.previewWork.wait()

        let preview = try XCTUnwrap(editing.presentedPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        XCTAssertNil(preview.render)
        XCTAssertNil(editing.previewFailure)
        XCTAssertNotNil(editing.strokeOutline)
        XCTAssertTrue(editing.previewDetail.contains("bounds outline"))
        let count = 162 * 33 * 33
        XCTAssertEqual(try preview.proposal.validatedEdits().first?.cells?.count, count)
        let before = await document.history()
        XCTAssertTrue(before.entries.isEmpty)

        editing.apply()
        await editing.waitForAction()
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries.first?.changedBlocks, count)
        let applied = try await document.readSelection(BlockSelection(.init(x: 0, y: 0, z: -16), .init(x: 0, y: 0, z: -16)))
        XCTAssertEqual(applied.state(.zero), gold)
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.readSelection(BlockSelection(.init(x: 0, y: 0, z: -16), .init(x: 0, y: 0, z: -16)))
        XCTAssertEqual(undone.state(.zero), .air)
        await editing.finish()
    }

    func testEveryIntegerWidthSurvivesInputAndOnlyTheBoundsClamp() {
        let model = EditingBrushModel()
        for width in 1...33 {
            model.brushWidth = width
            XCTAssertEqual(model.brushWidth, width)
        }
        for input in [Int.min, -1, 0] {
            model.brushWidth = input
            XCTAssertEqual(model.brushWidth, 1)
        }
        for input in [34, Int.max] {
            model.brushWidth = input
            XCTAssertEqual(model.brushWidth, 33)
        }
    }

    func testPaintEraseAndTerrainKeepTheSameEvenWidthWithSeparateHeightAndAmount() async {
        let document = WorldDocument(world: URL(fileURLWithPath: "/brush-width-memory")) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.brushModel.brushHeight = 7
        editing.brushModel.terrainAmount = 3
        editing.brushModel.brushShape = .box
        editing.brushModel.terrainShape = .square
        editing.brushModel.brushWidth = 2
        for tool in [PointerTool.paint, .erase, .terrain] {
            editing.choosePointerTool(tool)
            XCTAssertEqual(editing.brushSettings.width, 2)
            XCTAssertEqual(editing.brushSettings.offsets.count, tool == .terrain ? 4 : 8)
            XCTAssertEqual(editing.brushModel.brushHeight, 7)
            XCTAssertEqual(editing.brushModel.terrainAmount, 3)
        }
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await editing.finish()
    }
}
