import Formats
import WorldModel
import XCTest

final class BedrockWarningTests: XCTestCase {
    func testUnknownPrimaryPaletteStateHasAVisibleWarningAndKeepsItsTypedData() throws {
        let version = try BedrockTranslation.shared.get().bedrockVersion
        let state = NBT.compound(["name": .string("example:unmapped"), "states": .compound(["custom": .byte(1)]), "version": .int(Int32(version))])
        let document = try BedrockDocument(root(state))
        XCTAssertTrue(document.warnings.contains { $0.contains("No Java mapping for example:unmapped") })
        XCTAssertEqual(document.states, [state])
        XCTAssertEqual(document.root["structure"]?["palette"]?["default"]?["block_palette"], .list(type: 10, [state]))
    }

    func testANewerSchemaDoesNotSilentlySkipConversionDiagnostics() throws {
        let state = NBT.compound(["name": .string("minecraft:stone"), "states": .compound([:]), "version": .int(.max)])
        let document = try BedrockDocument(root(state))
        XCTAssertTrue(document.warnings.contains { $0.contains("newer than the supported") })
        XCTAssertEqual(document.states, [state])
    }

    private func root(_ state: NBT) -> NBT {
        .compound([
            "format_version": .int(1), "size": .list(type: 3, [.int(1), .int(1), .int(1)]),
            "structure_world_origin": .list(type: 3, [.int(0), .int(0), .int(0)]),
            "structure": .compound([
                "block_indices": .list(type: 9, [.list(type: 3, [.int(0)]), .list(type: 3, [.int(-1)])]),
                "entities": .list(type: 10, []),
                "palette": .compound(["default": .compound(["block_palette": .list(type: 10, [state]), "block_position_data": .compound([:])])]),
            ]),
        ])
    }
}
