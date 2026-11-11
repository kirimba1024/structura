import Formats
import Foundation
import WorldModel
import XCTest

final class StructureFileFormatTests: XCTestCase {
    func testTypedCodecsKeepTheContainerInsideTextAndRejectTheWrongEncoding() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let root = try StructureFormat.root(value, spongeVersion: 3)
        let text = try StructureFormat.encodedRoot(root, format: .snbt)
        let binary = try StructureFormat.encodedRoot(root, format: .schem)
        let loadedText = try StructureFormat.load(text, format: .snbt)
        let loadedBinary = try StructureFormat.load(binary, format: .schem)
        XCTAssertNil(loadedText.blocks)
        XCTAssertEqual((loadedText.root["Schematic"] ?? loadedText.root)["Version"], .int(3))
        XCTAssertEqual(try StructureFormat.read(loadedText.root).state(.zero), value.state(.zero))
        XCTAssertEqual(StructureFormat.fullRoot(loadedBinary.root, blocks: loadedBinary.blocks), root)
        XCTAssertThrowsError(try StructureFormat.load(text, format: .nbt))
        XCTAssertThrowsError(try StructureFormat.load(binary, format: .snbt))
        for format in StructureFileFormat.allCases {
            XCTAssertEqual(StructureFileFormat(fileExtension: format.rawValue.uppercased()), format)
        }
        XCTAssertNil(StructureFileFormat(fileExtension: "json"))
    }
}
