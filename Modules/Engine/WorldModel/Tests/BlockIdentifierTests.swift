import WorldModel
import XCTest

final class BlockIdentifierTests: XCTestCase {
    func testMalformedPropertiesAreRejectedWithoutDroppingOrRenamingFields() {
        for properties in [
            ",axis=x", "axis=x,", "axis=x,,waterlogged=true", "=axis=x", "axis==x", "axis=x=",
            "axis=", "=x", "[axis=x", "axis=x]", "axis=x,axis=y",
        ] {
            let identifier = "minecraft:oak_log[\(properties)]"
            XCTAssertThrowsError(try BlockState(identifier: identifier), identifier)
        }
    }

    func testNamesAndForeignPropertiesRoundTrip() throws {
        let samples = [
            BlockState.air,
            BlockState(name: "minecraft:oak_log", properties: ["axis": "x"]),
            BlockState(name: "example:machines/controller", properties: ["example:variant": "custom", "axis": "diagonal"]),
        ]
        for state in samples {
            XCTAssertEqual(try BlockState(identifier: state.identifier), state)
        }
        XCTAssertEqual(try BlockState(identifier: "stone"), BlockState(name: "minecraft:stone", properties: [:]))
        XCTAssertEqual(try BlockState(identifier: "stone[]"), BlockState(name: "minecraft:stone", properties: [:]))
    }
}
