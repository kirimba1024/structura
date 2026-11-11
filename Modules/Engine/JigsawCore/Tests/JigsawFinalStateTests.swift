import Formats
import Foundation
import JigsawCore
import WorldModel
import XCTest

final class JigsawFinalStateTests: XCTestCase {
    private struct Native: Decodable { let cases: [Sample] }

    private struct Sample: Decodable {
        let input: String
        let accepted: Bool
        let state: String?
    }

    func testFinalStatesMatchNativeReplacementParserWithoutChangingTheStoredString() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "NativeJigsawFinalStates", withExtension: "json", subdirectory: "Fixtures"))
        let samples = try JSONDecoder().decode(Native.self, from: Data(contentsOf: url)).cases
        XCTAssertEqual(samples.count, 15)
        for sample in samples {
            let connector = JigsawConnector(point: .zero, finalState: sample.input)
            if sample.accepted {
                let actual = try JigsawFinalState.parse(sample.input)
                let expected = try XCTUnwrap(sample.state).replacingOccurrences(of: "Block{", with: "").replacingOccurrences(of: "}", with: "")
                XCTAssertEqual(actual, try BlockState(identifier: expected), sample.input)
                try connector.validate()
                XCTAssertEqual(try connector.block().objects[0].data["final_state"], .string(sample.input))
            } else {
                XCTAssertThrowsError(try JigsawFinalState.parse(sample.input), sample.input)
                XCTAssertThrowsError(try connector.validate(), sample.input)
            }
        }
    }

    func testOrdinaryBlockStateValidationStaysStrictAndForeignDataIsKept() throws {
        let native = "minecraft:acacia_fence[east=false,north=false,south=false,waterlogged=false,west=false]]"
        XCTAssertNoThrow(try JigsawFinalState.parse(native))
        XCTAssertThrowsError(try BlockCatalog.resolve(native))
        let custom = "example:building[mode=blue]ignored"
        XCTAssertEqual(try JigsawFinalState.parse(custom), BlockState(name: "example:building", properties: ["mode": "blue"]))
        XCTAssertEqual(try JigsawConnector(point: .zero, finalState: custom).block().objects[0].data["final_state"], .string(custom))
        for value in [
            "", "minecraft:", "minecraft:does_not_exist", "minecraft:stone[mode=blue]", "minecraft:stone{broken", "minecraft:stone[west=]",
            "minecraft:stone[foo=bar,foo=baz]",
        ] {
            XCTAssertThrowsError(try JigsawFinalState.parse(value), value)
        }
    }
}
