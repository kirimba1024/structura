import Foundation
import WorldModel
import XCTest

final class NBTUnicodeIdentityTests: XCTestCase {
    private let composed = "\u{e9}"
    private let decomposed = "e\u{301}"

    func testCanonicalVariantsHaveIndependentValuesPathsAndCopyOnWrite() throws {
        var fields = NBTCompound()
        fields[composed] = .long(1)
        fields[decomposed] = .long(2)
        let original = NBT.compound(fields)
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(original[composed], .long(1))
        XCTAssertEqual(original[decomposed], .long(2))
        let first = NBTPath.Component.key(composed)
        let second = NBTPath.Component.key(decomposed)
        XCTAssertEqual(Set([first, second]).count, 2)
        let changed = try NBTPath(components: [second]).replacing(in: original, with: .long(3))
        XCTAssertEqual(changed[composed], .long(1))
        XCTAssertEqual(changed[decomposed], .long(3))
        XCTAssertEqual(original[decomposed], .long(2))
    }

    func testStringValuesAndFieldNamesKeepTheirExactIdentity() {
        XCTAssertNotEqual(NBT.string(composed), .string(decomposed))
        XCTAssertEqual(Set([NBT.string(composed), .string(decomposed)]).count, 2)
        let first = NBT.compound([composed: .byte(1)])
        let second = NBT.compound([decomposed: .byte(1)])
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]).count, 2)
    }

    func testCodablePreservesBothNamesAndKeepsTheExistingOrdinaryShape() throws {
        var fields = NBTCompound()
        fields[composed] = .string(composed)
        fields[decomposed] = .string(decomposed)
        let root = NBT.compound(fields)
        let encoded = try JSONEncoder().encode(root)
        let decoded = try JSONDecoder().decode(NBT.self, from: encoded)
        XCTAssertEqual(decoded, root)
        XCTAssertEqual(decoded[composed], .string(composed))
        XCTAssertEqual(decoded[decomposed], .string(decomposed))
        let ordinary = try JSONSerialization.jsonObject(with: JSONEncoder().encode(NBT.compound(["kept": .long(7)]))) as? [String: Any]
        let compound = ordinary?["compound"] as? [String: Any]
        XCTAssertNotNil(compound?["_0"] as? [String: Any])
    }
}
