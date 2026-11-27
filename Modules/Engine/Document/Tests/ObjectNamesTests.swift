import Document
import Foundation
import WorldModel
import XCTest

final class ObjectNamesTests: XCTestCase {
    func testCompleteLiteralNamesKeepArraysExtrasUnicodeAndOriginalNBT() {
        let cases = [
            (#""Dinnerbone""#, "Dinnerbone"),
            (#"{"text":"Dinner","extra":[{"text":"bone"}]}"#, "Dinnerbone"),
            (#"["Dinner",{"text":"bone"}]"#, "Dinnerbone"),
            (#"{"text":"Снег ","extra":[{"text":"☃","extra":["! 😸"]}]}"#, "Снег ☃! 😸"),
            ("Grumm", "Grumm"),
        ]
        for (raw, expected) in cases {
            let entity = entity(raw)
            let original = entity.data
            XCTAssertEqual(ObjectNames.label(entity), "\(expected) (Cow)")
            XCTAssertEqual(entity.data, original)
        }
    }

    func testExistingFallbacksRemainForEmptyUnsupportedMalformedAndDeepValues() {
        let excessive = String(repeating: "[", count: 513) + #""Name""# + String(repeating: "]", count: 513)
        for raw in [#""""#, #"{"text":""}"#, "{}", "null", "true", "123", #"{"translate":"Dinnerbone"}"#, "{broken", excessive] {
            XCTAssertEqual(ObjectNames.label(entity(raw)), "\(raw) (Cow)")
        }
        let translated = #"{"translate":"unknown.key","extra":["tail"]}"#
        XCTAssertEqual(ObjectNames.label(entity(translated)), "\(translated) (Cow)")
        XCTAssertEqual(ObjectNames.label(entity("")), "Cow")
        let accepted = String(repeating: "[", count: 300) + #""Name""# + String(repeating: "]", count: 300)
        XCTAssertEqual(ObjectNames.label(entity(accepted)), "Name (Cow)")
    }

    func testItemIdentityAndStackCountRemainInTheCompleteCustomLabel() {
        let root: NBT = .compound([
            "CustomName": .string(#"{"text":"Oak ","extra":["gift"]}"#),
            "Item": .compound(["id": .string("minecraft:oak_log"), "Count": .byte(3)]),
        ])
        let item = WorldEntity(id: "minecraft:item", position: .zero, yaw: 0, data: root)
        XCTAssertEqual(ObjectNames.label(item), "Oak gift (Oak Log × 3)")
        XCTAssertEqual(item.data, root)
    }

    private func entity(_ name: String) -> WorldEntity {
        WorldEntity(
            id: "minecraft:cow", position: .zero, yaw: 0,
            data: .compound(["id": .string("minecraft:cow"), "CustomName": .string(name), "mod:long": .long(9_007_199_254_740_993)]))
    }
}
