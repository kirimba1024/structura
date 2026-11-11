import Foundation
import WorldModel
import XCTest

final class NBTPathTests: XCTestCase {
    func testCombiningMarksAfterPathSeparatorsBelongToTheFieldName() throws {
        let root = NBT.compound([
            "root": .compound(["\u{301}child": .list(type: 3, [.int(7)])])
        ])
        let path = try NBTPath("root.\u{301}child[0]")
        XCTAssertEqual(path.components, [.key("root"), .key("\u{301}child"), .index(0)])
        XCTAssertEqual(path.value(in: root), .int(7))
        let changed = try path.replacing(in: root, with: .int(9))
        XCTAssertEqual(path.value(in: changed), .int(9))
        XCTAssertEqual(path.value(in: root), .int(7))
    }

    func testByteArrayIndicesAreOffsetsIntoTheValueIncludingDataSlices() throws {
        let backing = Data([0x12, 0x80, 0x01, 0xff])
        let bytes = backing.dropFirst()
        XCTAssertGreaterThan(bytes.startIndex, 0)
        let root = NBT.compound(["bytes": .bytes(bytes), "other": .long(42)])
        for (index, expected) in [Int8.min, 1, -1].enumerated() {
            let path = try NBTPath("bytes[\(index)]")
            XCTAssertEqual(path.value(in: root), .byte(expected))
            let changed = try path.replacing(in: root, with: .byte(7))
            var expectedBytes = [UInt8](bytes)
            expectedBytes[index] = 7
            XCTAssertEqual(changed["bytes"], .bytes(Data(expectedBytes)))
            XCTAssertEqual(changed["other"], .long(42))
        }
        XCTAssertEqual(root["bytes"], .bytes(Data([0x80, 0x01, 0xff])))
        XCTAssertEqual(backing, Data([0x12, 0x80, 0x01, 0xff]))
    }

    func testByteArrayEditsRejectInvalidOffsetsAndKeepTheOriginalTag() throws {
        for bytes in [Data(), Data([7, 8]).dropFirst()] {
            let root = NBT.compound(["bytes": .bytes(bytes)])
            for index in [-1, bytes.count, Int.max] {
                let path = NBTPath(components: [.key("bytes"), .index(index)])
                XCTAssertNil(path.value(in: root))
                XCTAssertThrowsError(try path.replacing(in: root, with: .byte(1)))
            }
        }
        let root = NBT.compound(["bytes": .bytes(Data([7, 8]).dropFirst())])
        XCTAssertThrowsError(try NBTPath("bytes[0]").replacing(in: root, with: .int(1)))
        XCTAssertThrowsError(try NBTPath("bytes[0].child").replacing(in: root, with: .byte(1)))
    }
}
