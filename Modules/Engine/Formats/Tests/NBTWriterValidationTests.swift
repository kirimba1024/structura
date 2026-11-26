import Formats
import Foundation
import WorldModel
import XCTest

final class NBTWriterValidationTests: XCTestCase {
    func testEveryPayloadAndBothByteOrdersPassTheSameValidationAndReadBackExactly() throws {
        let values: [NBT] =
            [
                .byte(.min), .short(.max), .int(.min), .long(.min), .float(-0.0), .double(.infinity),
                .string("zero\0e\u{301}😀"), .bytes(Data([0, 127, 128, 255])), .ints([.min, .max]), .longs([0, .max]),
                .list(type: 7, [.bytes(Data()), .bytes(Data([255]))]), .compound(["nested": .short(7)]),
            ] + (0...12).map { .list(type: UInt8($0), []) }
        for littleEndian in [false, true] {
            for value in values {
                let root = NBT.compound(["e\u{301}😀": value])
                try NBTWriter.validate(root, littleEndian: littleEndian)
                let data = try NBTWriter.encode(root, littleEndian: littleEndian)
                var reader = NBTReader(data, littleEndian: littleEndian)
                let decoded = try reader.read()
                XCTAssertTrue(decoded == root)
                XCTAssertEqual(try NBTWriter.encode(decoded, littleEndian: littleEndian), data)
            }
        }
    }

    func testMalformedListsAndNonCompoundRootsKeepTheEncoderRefusal() throws {
        let values: [NBT] = [
            .int(1), .list(type: 1, []), .compound(["v": .list(type: 13, [])]),
            .compound(["v": .list(type: 3, [.byte(1)])]), .compound(["v": .list(type: 0, [.byte(1)])]),
        ]
        for littleEndian in [false, true] {
            for value in values { assertSameRefusal(value, littleEndian: littleEndian) }
        }
        let tooManyInts = NBT.compound(["v": .ints([Int32](repeating: 1, count: 8_388_609))])
        assertSameRefusal(tooManyInts, littleEndian: false)
        assertSameRefusal(tooManyInts, littleEndian: true)
    }

    func testStringAndFieldNameLimitsFollowTheSelectedEncoding() throws {
        let cases: [(String, Bool, Bool)] = [
            (String(repeating: "a", count: 65_535), true, true),
            (String(repeating: "a", count: 65_536), false, false),
            (String(repeating: "\0", count: 32_767), true, true),
            (String(repeating: "\0", count: 32_768), false, true),
            (String(repeating: "😀", count: 10_922), true, true),
            (String(repeating: "😀", count: 10_923), false, true),
        ]
        for (text, bigValid, littleValid) in cases {
            for littleEndian in [false, true] {
                for root in [NBT.compound(["v": .string(text)]), NBT.compound([text: .byte(1)])] {
                    if littleEndian ? littleValid : bigValid {
                        XCTAssertNoThrow(try NBTWriter.validate(root, littleEndian: littleEndian))
                        XCTAssertNoThrow(try NBTWriter.encode(root, littleEndian: littleEndian))
                    } else {
                        assertSameRefusal(root, littleEndian: littleEndian)
                    }
                }
            }
        }
    }

    func testTotalByteLimitIncludesTheHeaderFieldNameAndFinalCompoundTag() throws {
        let count = (64 << 20) - 12
        try autoreleasepool {
            let root = NBT.compound(["v": .bytes(Data(count: count))])
            try NBTWriter.validate(root)
            try NBTWriter.validate(root, littleEndian: true)
            XCTAssertEqual(try NBTWriter.encode(root).count, 64 << 20)
        }
        autoreleasepool {
            let root = NBT.compound(["v": .bytes(Data(count: count + 1))])
            assertSameRefusal(root, littleEndian: false)
            assertSameRefusal(root, littleEndian: true)
        }
    }

    func testDepthAndAggregateNodeLimitsRemainEnforced() throws {
        var deep = NBT.byte(1)
        for _ in 0..<511 { deep = .compound(["v": deep]) }
        try NBTWriter.validate(deep)
        deep = .compound(["v": deep])
        assertSameRefusal(deep, littleEndian: false)
        let leaf = NBT.list(type: 1, [NBT](repeating: .byte(1), count: 4096))
        let group = NBT.list(type: 9, [NBT](repeating: leaf, count: 512))
        let root = NBT.compound(["v": .list(type: 9, [NBT](repeating: group, count: 4))])
        XCTAssertThrowsError(try NBTWriter.validate(root)) { XCTAssertTrue($0.localizedDescription.contains("depth or size limit")) }
    }

    private func assertSameRefusal(_ root: NBT, littleEndian: Bool, file: StaticString = #filePath, line: UInt = #line) {
        func error(_ work: () throws -> Void) -> String? {
            do {
                try work()
                return nil
            } catch { return error.localizedDescription }
        }
        let encoded = error { _ = try NBTWriter.encode(root, littleEndian: littleEndian) }
        let validated = error { try NBTWriter.validate(root, littleEndian: littleEndian) }
        XCTAssertNotNil(encoded, file: file, line: line)
        XCTAssertEqual(validated, encoded, file: file, line: line)
    }
}
