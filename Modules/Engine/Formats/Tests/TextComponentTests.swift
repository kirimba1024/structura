import Formats
import WorldModel
import XCTest

final class TextComponentTests: XCTestCase {
    func testLiteralProfileKeepsUnsupportedComponentsInsteadOfReturningPartialText() {
        let literal = #"{"text":"Dinner","extra":[{"text":"bone"}]}"#
        XCTAssertEqual(TextComponent.plainText(literal, literalOnly: true), "Dinnerbone")
        for raw in [#"{"translate":"unknown.key","extra":["tail"]}"#, #"{"text":"head","extra":[{"score":{"value":"42"}}]}"#, "null", "123"] {
            XCTAssertEqual(TextComponent.plainText(raw, literalOnly: true), raw)
        }
        XCTAssertEqual(TextComponent.plainText(#"{"translate":"unknown.key","extra":["tail"]}"#), "tail")
    }

    func testStringsArraysAndNestedExtrasKeepTheirOrderAndUnicode() {
        XCTAssertEqual(TextComponent.plainText(#""Plain ☃""#), "Plain ☃")
        XCTAssertEqual(TextComponent.plainText(#"["A",{"text":"B","extra":["C",{"text":"D"}]}]"#), "ABCD")
        XCTAssertEqual(TextComponent.plainText(#"{"text":"A","extra":[{"text":"B","extra":["C"]},"D"]}"#), "ABCD")
        XCTAssertEqual(TextComponent.plainText(#"{"translate":"unknown.key","extra":["fallback"]}"#), "fallback")
    }

    func testMalformedAndUnsupportedValuesKeepTheExistingFallback() {
        for raw in ["Plain text", "{broken", ""] { XCTAssertEqual(TextComponent.plainText(raw), raw) }
        for raw in ["null", "true", "123", #"{"score":{"value":"42"}}"#] { XCTAssertEqual(TextComponent.plainText(raw), "") }
        XCTAssertEqual(TextComponent.plainText(#"{"text":7,"extra":"ignored"}"#), "")
    }

    func testDeepComponentsAreBoundedWithoutLosingTheirOriginalText() {
        let accepted = String(repeating: "[", count: 300) + #""A""# + String(repeating: "]", count: 300)
        XCTAssertEqual(TextComponent.plainText(accepted), "A")
        let excessive = String(repeating: "[", count: 513) + #""A""# + String(repeating: "]", count: 513)
        XCTAssertEqual(TextComponent.plainText(excessive), excessive)
    }

    func testBedrockSignsUseTheSameTextAndPreserveTypedForeignFields() throws {
        let messages = [#"{"text":"A","extra":["B"]}"#, #"["C",{"text":"D"}]"#, "{broken"]
        let root: NBT = .compound([
            "id": .string("minecraft:sign"),
            "front_text": .compound(["messages": .list(type: 8, messages.map(NBT.string))]),
            "mod:long": .long(9_007_199_254_740_993), "mod:bytes": .bytes(Data([0, 128, 255])),
        ])
        let object = BlockEntity(position: .zero, data: root)
        let converted = try BedrockObjectNBT.bedrock(object)
        XCTAssertEqual(converted["FrontText"]?["Text"], .string("AB\nCD\n{broken"))
        XCTAssertEqual(converted["StructuraJavaNBT"], root)
        XCTAssertEqual(converted["mod:long"], root["mod:long"])
        XCTAssertEqual(converted["mod:bytes"], root["mod:bytes"])
        XCTAssertEqual(object.data, root)
    }
}
