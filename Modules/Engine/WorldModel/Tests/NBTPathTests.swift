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
        XCTAssertEqual(path.text, "root.\u{301}child[0]")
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

    func testPrintedPathsDistinguishLiteralSeparatorsFromNestedFieldsAndIndices() throws {
        let root = NBT.compound([
            "a.b": .int(1), "a": .compound(["b": .int(2)]),
            "Items[0]": .int(3), "Items": .list(type: 3, [.int(4)]), ".edge.": .int(5), "": .int(6),
            "root": .compound(["a.b": .list(type: 10, [.compound(["x": .int(7)])])]),
        ])
        let cases: [([NBTPath.Component], String)] = [
            ([.key("a.b")], #"["a.b"]"#), ([.key("a"), .key("b")], "a.b"),
            ([.key("Items[0]")], #"["Items[0]"]"#), ([.key("Items"), .index(0)], "Items[0]"),
            ([.key(".edge.")], #"[".edge."]"#), ([.key("")], #"[""]"#),
            ([.key("root"), .key("a.b"), .index(0), .key("x")], #"root["a.b"][0].x"#),
        ]
        for (components, expected) in cases {
            let printed = NBTPath(components: components).text
            XCTAssertEqual(printed, expected)
            let path = try NBTPath(printed)
            XCTAssertEqual(path.components, components)
            let changed = try path.replacing(in: root, with: .int(99))
            XCTAssertEqual(path.value(in: changed), .int(99))
            for (other, _) in cases where other != components {
                let neighbor = NBTPath(components: other)
                XCTAssertEqual(neighbor.value(in: changed), neighbor.value(in: root))
            }
        }
    }

    func testQuotedKeysRetainEscapesControlCharactersAndExactUnicodeIdentity() throws {
        let controls = try (Array(0...31) + Array(127...159)).map { "control" + String(try XCTUnwrap(UnicodeScalar($0))) }
        let keys =
            [
                "quote\"inside", "quote\"", "back\\slash", "tail\\", "line\nfeed", "carriage\rreturn", "tab\there", " spaced ", "a]b",
                "\u{e9}.field", "e\u{301}.field", "emoji😀.field", "\u{2028}separator", "\u{2029}separator", "",
            ] + controls
        var fields = NBTCompound()
        for (index, key) in keys.enumerated() { fields[key] = .int(Int32(index)) }
        let root = NBT.compound(fields)
        XCTAssertEqual(fields.count, keys.count)
        for (index, key) in keys.enumerated() {
            let text = NBTPath(components: [.key(key)]).text
            let parsed = try NBTPath(text)
            XCTAssertEqual(parsed.components, [.key(key)])
            XCTAssertEqual(parsed.value(in: root), .int(Int32(index)))
            var expected = fields
            expected[key] = .int(9999)
            XCTAssertEqual(try parsed.replacing(in: root, with: .int(9999)), .compound(expected))
        }
        XCTAssertEqual(try NBTPath(#"["\u0061.b"]"#).components, [.key("a.b")])
        XCTAssertEqual(try NBTPath(#"["emoji \uD83D\uDE00"]"#).components, [.key("emoji 😀")])
        for key in ["space key", "a]b", "quote\"inside", "back\\slash"] {
            XCTAssertEqual(try NBTPath(key).components, [.key(key)])
        }
    }

    func testRootListsAndNestedTypedArraysUseTheSameIndexNotation() throws {
        let root = NBT.list(type: 10, [.compound(["a.b": .list(type: 11, [.ints([3, 4]), .ints([5, 6])])])])
        let path = try NBTPath(#"[0]["a.b"][0][1]"#)
        XCTAssertEqual(path.components, [.index(0), .key("a.b"), .index(0), .index(1)])
        XCTAssertEqual(path.text, #"[0]["a.b"][0][1]"#)
        XCTAssertEqual(path.value(in: root), .int(4))
        let changed = try path.replacing(in: root, with: .int(9))
        XCTAssertEqual(changed, .list(type: 10, [.compound(["a.b": .list(type: 11, [.ints([3, 9]), .ints([5, 6])])])]))
        XCTAssertEqual(path.value(in: root), .int(4))
    }

    func testMalformedQuotedPathsNeverAcceptAPrefixOrAnInvalidIndex() {
        for text in [
            "", ".a", "a.", "a..b", "a.[0]", "[", "[]", "[-1]", "[184467440737095516160]", "a[0]tail",
            #"["a.b""#, #"["a.b"]tail"#, #"["a.b"]]"#, #"["tail\"]"#, #"["a\q"]"#, #"["\uD800"]"#, #"["x" ]"#,
        ] {
            XCTAssertThrowsError(try NBTPath(text), text)
        }
    }

    func testQuotedKeysAndRootIndicesKeepTheExisting64ComponentLimit() throws {
        let fields = Array(repeating: NBTPath.Component.key("a.b"), count: 64)
        XCTAssertEqual(try NBTPath(NBTPath(components: fields).text).components, fields)
        XCTAssertThrowsError(try NBTPath(NBTPath(components: fields + [.key("tail")]).text))
        let indices = String(repeating: "[0]", count: 64)
        XCTAssertEqual(try NBTPath(indices).components, Array(repeating: .index(0), count: 64))
        XCTAssertThrowsError(try NBTPath(indices + "[0]"))
    }
}
