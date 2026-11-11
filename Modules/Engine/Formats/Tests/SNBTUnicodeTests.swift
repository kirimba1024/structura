import Formats
import WorldModel
import XCTest

final class SNBTUnicodeTests: XCTestCase {
    func testQuotedCombiningMarksAndJoinersRoundTripWithoutChangingScalars() throws {
        for prefix in ["\u{301}", "\u{20dd}", "\u{fe0f}", "\u{200d}"] {
            let key = prefix + "name"
            let text = prefix + "value"
            let original = NBT.compound([key: .string(text)])
            let decoded = try SNBT.decode(SNBT.encode(original))
            XCTAssertEqual(decoded, original)
            let result = try XCTUnwrap(decoded[key]?.text)
            XCTAssertEqual(result.unicodeScalars.map(\.value), text.unicodeScalars.map(\.value))
        }
    }

    func testUnquotedCombiningMarksDoNotHideSeparators() throws {
        let value = try SNBT.decode("{name:\u{301}value,other:\u{20dd}text}")
        XCTAssertEqual(value["name"], .string("\u{301}value"))
        XCTAssertEqual(value["other"], .string("\u{20dd}text"))
    }

    func testEscapedQuotesAndBackslashesBeforeCombiningMarksStayInTheString() throws {
        let text = "\"\u{301}\\\u{301}\n\r\t\u{8}\u{c}'/😀"
        let original = NBT.compound(["text": .string(text)])
        let decoded = try SNBT.decode(SNBT.encode(original))
        let result = try XCTUnwrap(decoded["text"]?.text)
        XCTAssertEqual(result.unicodeScalars.map(\.value), text.unicodeScalars.map(\.value))
    }

    func testUnicodeEscapesStillRequireCompleteSurrogatePairs() throws {
        let value = try SNBT.decode("{text:\"\\u0301\\uD83D\\uDE00\"}")
        XCTAssertEqual(value["text"], .string("\u{301}😀"))
        for escape in ["\\uD800", "\\uDC00", "\\uD800\\u0041", "\\u12", "\\uZZZZ", "\\u+123", "\\u-000"] {
            XCTAssertThrowsError(try SNBT.decode("{text:\"" + escape + "\"}"))
        }
    }
}
