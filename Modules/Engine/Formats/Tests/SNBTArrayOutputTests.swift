import Formats
import Foundation
import WorldModel
import XCTest

final class SNBTArrayOutputTests: XCTestCase {
    func testTypedArraysMatchThePreviousBytesAcrossChunkBoundariesAndRoundTrip() throws {
        let bytes = Data((0..<262_144).map { UInt8(truncatingIfNeeded: $0) })
        let ints = (0..<16_384).map { $0 % 2 == 0 ? Int32.min : Int32.max }
        let longs = (0..<16_384).map { $0 % 2 == 0 ? UInt64(bitPattern: Int64.min) : UInt64(Int64.max) }
        let cases: [(NBT, String)] = [
            (.bytes(bytes), "[B;" + bytes.map { "\(Int8(bitPattern: $0))b" }.joined(separator: ",") + "]"),
            (.ints(ints), "[I;" + ints.map(String.init).joined(separator: ",") + "]"),
            (.longs(longs), "[L;" + longs.map { "\(Int64(bitPattern: $0))L" }.joined(separator: ",") + "]"),
        ]
        for (value, previous) in cases {
            let text = try SNBT.encode(value)
            XCTAssertEqual(text.utf8.count, previous.utf8.count)
            XCTAssertTrue(text.utf8.elementsEqual(previous.utf8))
            XCTAssertTrue(try SNBT.decode("{value:" + text + "}")["value"] == value)
        }
    }

    func testEmptyArraysAndNestedTypedListsKeepTheirLayoutAndSignedBits() throws {
        for (value, expected) in [(NBT.bytes(Data()), "[B;]"), (.ints([]), "[I;]"), (.longs([]), "[L;]")] {
            XCTAssertEqual(try SNBT.encode(value), expected)
        }
        let value = NBT.list(type: 7, [.bytes(Data()), .bytes(Data([0, 127, 128, 255]))])
        let text = try SNBT.encode(value)
        XCTAssertEqual(text, "[[B;], [B;0b,127b,-128b,-1b]]")
        XCTAssertTrue(try SNBT.decode("{value:" + text + "}")["value"] == value)
    }

    func testNativeValidLongArrayStopsAtTheTextLimit() throws {
        let values = [UInt64](repeating: UInt64(Int64.max), count: (64 << 20) / 21 + 1)
        XCTAssertThrowsError(try SNBT.encode(.longs(values))) {
            XCTAssertEqual($0.localizedDescription, "SNBT exceeds 64 MiB")
        }
    }

    func testBinaryValidationAndNonFiniteNumbersRemainRejected() throws {
        let invalid: [NBT] = [
            .list(type: 13, []), .list(type: 3, [.byte(1)]), .list(type: 0, [.byte(1)]),
            .compound(["text": .string(String(repeating: "\0", count: 32_768))]), .float(.infinity), .double(.nan),
        ]
        for value in invalid { XCTAssertThrowsError(try SNBT.encode(value)) }
        var deep: NBT = .bytes(Data([1]))
        for _ in 0..<512 { deep = .compound(["v": deep]) }
        XCTAssertThrowsError(try SNBT.encode(deep))
    }
}
