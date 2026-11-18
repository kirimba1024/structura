import Document
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Editing

@MainActor final class SelectionConditionsTests: XCTestCase {
    func testLegacyHeightRulesRefuseMaterialAndPasteInputsWhileTheGeneralParserStillSupportsThem() throws {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
        let placement = PlacementPlan(clipboard: value, origin: .zero)
        for expression in ["y=1..3", "!y=1..3", "stone | y=1..3", "nbt.Count=3b & y=1..3"] {
            XCTAssertTrue(try BlockExpression.predicate(expression).hasHeightLimit)
            let input = MaterialEditInput(identifier: "glass", filter: expression)
            XCTAssertThrowsError(try input.edit(in: .init(.zero, .zero), erase: false)) { error in
                XCTAssertTrue(error.localizedDescription.contains("selection sets the area"))
            }
            XCTAssertThrowsError(try PasteOptions(filter: expression).applying(to: placement)) { error in
                XCTAssertTrue(error.localizedDescription.contains("selection sets the area"))
            }
        }
        XCTAssertTrue(try BlockExpression.predicate("y=1..3").matches(stone, at: .init(x: 0, y: 2, z: 0), object: nil))
        XCTAssertFalse(try BlockExpression.predicate("y=1..3").matches(stone, at: .zero, object: nil))
    }

    func testRemovingOnlyTheOldHeightLimitKeepsMaterialAndPropertyConditions() throws {
        var form = try XCTUnwrap(BlockConditionSet(expression: "oak_log & @axis=x & y=1..3"))
        form.height = nil
        let input = MaterialEditInput(identifier: "glass", filter: form.expression)
        let edit = try input.edit(in: .init(.zero, .zero), erase: false)
        let point = BlockPosition(x: 2, y: 100, z: 3)
        XCTAssertTrue(edit.predicate.matches(BlockState(name: "minecraft:oak_log", properties: ["axis": "x"]), at: point, object: nil))
        XCTAssertFalse(edit.predicate.matches(BlockState(name: "minecraft:oak_log", properties: ["axis": "y"]), at: point, object: nil))
        XCTAssertFalse(edit.predicate.matches(BlockState(name: "minecraft:stone", properties: [:]), at: point, object: nil))
    }

    func testAdvancedNBTConditionsKeepTheirTypedMeaningAndExactInput() throws {
        let expression = "nbt.Custom=\"é | &\" & !air"
        let input = MaterialEditInput(identifier: "glass", filter: expression)
        let edit = try input.edit(in: .init(.zero, .zero), erase: false)
        let object = BlockEntity(position: .zero, data: .compound(["Custom": .string("é | &")]))
        XCTAssertTrue(edit.predicate.matches(BlockState(name: "minecraft:stone", properties: [:]), at: .zero, object: object))
        XCTAssertFalse(edit.predicate.matches(.air, at: .zero, object: object))
        XCTAssertEqual(Array(input.filter.utf8), Array(expression.utf8))
        XCTAssertNil(BlockConditionSet(expression: expression))
    }

    func testReplacementRefusesAnOldHeightRuleBeforeReadingOrChangingTheDocument() async throws {
        let reads = ReadCount()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/conditions-" + UUID().uuidString)) { _ in
            await reads.record()
            return nil
        }
        let editing = EditingSession(document: document) { _ in }
        editing.select(.init(.zero, .init(x: 1, y: 0, z: 0)))
        await editing.waitForSelection()
        await editing.rotationWork.wait()
        await editing.projections.waitUntilIdle()
        let before = await reads.value
        let expression = "nbt.Custom=\"é\" & y=-64..319"
        editing.materialModel.replacement.filterExpression = expression
        editing.proposeReplacement()
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("selection sets the area"), editing.statusModel.message)
        XCTAssertEqual(Array(editing.materialModel.replacement.filterExpression.utf8), Array(expression.utf8))
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let count = await reads.value
        XCTAssertEqual(count, before)
        await editing.finish()
    }

    private actor ReadCount {
        var value = 0
        func record() { value += 1 }
    }
}
