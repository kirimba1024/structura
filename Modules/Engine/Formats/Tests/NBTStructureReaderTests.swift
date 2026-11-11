import Formats
import Foundation
import XCTest

final class NBTStructureReaderTests: XCTestCase {
    func testFastStructureReaderRejectsUnsupportedEmptyListTagsLikeTheGeneralReader() throws {
        for tag: UInt8 in [13, 255] {
            var structure = NBTReader(emptyBlocks(tag: tag))
            var general = NBTReader(emptyBlocks(tag: tag))
            XCTAssertThrowsError(try structure.readStructure())
            XCTAssertThrowsError(try general.read())
        }
    }

    func testFastStructureReaderKeepsAcceptingEverySupportedEmptyListTag() throws {
        for tag: UInt8 in 0...12 {
            var structure = NBTReader(emptyBlocks(tag: tag))
            var general = NBTReader(emptyBlocks(tag: tag))
            let result = try structure.readStructure()
            let blocks = try XCTUnwrap(result.blocks)
            XCTAssertTrue(blocks.states.isEmpty)
            let expected = try general.read()
            XCTAssertEqual(expected["blocks"]?.items.count, 0)
            XCTAssertEqual(StructureFormat.fullRoot(result.root, blocks: blocks), expected)
        }
    }

    private func emptyBlocks(tag: UInt8) -> Data {
        Data([10, 0, 0, 9, 0, 6] + Array("blocks".utf8) + [tag, 0, 0, 0, 0, 0])
    }
}
