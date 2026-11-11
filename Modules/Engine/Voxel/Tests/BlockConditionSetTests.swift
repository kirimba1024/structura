import Foundation
import Voxel
import WorldModel
import XCTest

final class BlockConditionSetTests: XCTestCase {
    func testMaterialAlternativesDistributeTheCommonHeightAndExclusionConditions() throws {
        var form = BlockConditionSet()
        form.included = ["stone", "dirt", "oak_log[axis=x]"]
        form.excluded = ["oak_log[axis=y]"]
        form.height = -2...4
        form.contents = .solid
        let parsed = try XCTUnwrap(BlockConditionSet(expression: form.expression))
        XCTAssertEqual(parsed.included.count, 3)
        XCTAssertEqual(parsed.height, form.height)
        let predicate = try BlockExpression.predicate(form.expression)
        let states: [BlockState] = [
            .air, .omitted, .init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:dirt", properties: [:]),
            .init(name: "minecraft:oak_log", properties: ["axis": "x"]), .init(name: "minecraft:oak_log", properties: ["axis": "y"]),
        ]
        for state in states {
            for y in -4...6 {
                let expected =
                    (-2...4).contains(y) && ["minecraft:stone", "minecraft:dirt"].contains(state.name)
                    || (-2...4).contains(y) && state.name == "minecraft:oak_log" && state.properties["axis"] == "x"
                XCTAssertEqual(predicate.matches(state, at: .init(x: 0, y: y, z: 0), object: nil), expected)
            }
        }
        try equivalent(form.expression, parsed.expression, states: states)
    }

    func testStructuredConditionsKeepTheMeaningOfSupportedExactText() throws {
        let states: [BlockState] = [
            .air, .omitted, .init(name: "minecraft:water", properties: [:]), .init(name: "minecraft:oak_log", properties: ["axis": "x"]),
            .init(name: "minecraft:oak_log", properties: ["axis": "y"]),
        ]
        for text in ["", "*", "air & y=-1..2", "solid & !water & @axis=x", "oak_log[axis=x] & y=-2..2 | water & y=-2..2", "solid & y=-4..4 & y=-1..1 & !water"]
        {
            let form = try XCTUnwrap(BlockConditionSet(expression: text), text)
            try equivalent(text, form.expression, states: states)
        }
    }

    func testComplexInvalidOrOversizedInputStaysOutsideTheSimpleForm() {
        for text in [
            "nbt", "nbt.Items[0].Count=1b", "stone & dirt", "stone &", "!", "y=4..1", "stone & y=0..1 | dirt & y=2..3", "air | solid", "!@axis=x",
            String(repeating: " ", count: 65_537), (0..<65).map { "example:block_\($0)" }.joined(separator: "|"),
        ] {
            XCTAssertNil(BlockConditionSet(expression: text), text.prefix(80).description)
        }
    }

    func testMixtureRowsProduceTheSameRandomAndAxisDistributionsAsExactText() throws {
        let input = "3 * stone; 1 * dirt"
        let form = try XCTUnwrap(BlockMixture(expression: input))
        XCTAssertEqual(form.entries.map(\.weight), [3, 1])
        let area = BlockSelection(.zero, .init(x: 7, y: 7, z: 7))
        for axis: BlockAxis? in [nil, .x, .y, .z] {
            let before = try XCTUnwrap(BlockExpression.pattern(input, seed: 42, gradient: axis))
            let after = try XCTUnwrap(BlockExpression.pattern(form.expression, seed: 42, gradient: axis))
            for y in 0..<8 {
                for z in 0..<8 {
                    for x in 0..<8 {
                        let point = BlockPosition(x: x, y: y, z: z)
                        XCTAssertEqual(before.state(at: point, in: area), after.state(at: point, in: area))
                    }
                }
            }
        }
        for text in ["0*stone", "-1*stone", "1.5*stone", "1000001*stone", "stone;", ";dirt", "[", Array(repeating: "stone", count: 65).joined(separator: ";")] {
            XCTAssertNil(BlockMixture(expression: text), text)
        }
        XCTAssertEqual(BlockMixture(expression: "")?.entries, [])
    }

    private func equivalent(_ first: String, _ second: String, states: [BlockState]) throws {
        let a = try BlockExpression.predicate(first)
        let b = try BlockExpression.predicate(second)
        for state in states {
            for y in -6...6 {
                let point = BlockPosition(x: 2, y: y, z: 3)
                XCTAssertEqual(a.matches(state, at: point, object: nil), b.matches(state, at: point, object: nil), first + " → " + second)
            }
        }
    }
}
