import WorldModel
import XCTest

final class NBTHashingTests: XCTestCase {
    func testTypedValuesFloatingBitsAndListTypesRemainDistinctDictionaryKeys() {
        let values: [NBT] = [
            .byte(7), .short(7), .int(7), .long(7), .float(7), .double(7),
            .float(0), .float(-0.0), .double(0), .double(-0.0),
            .float(Float(bitPattern: 0x7fc0_0001)), .float(Float(bitPattern: 0x7fc0_0002)),
            .double(Double(bitPattern: 0x7ff8_0000_0000_0001)), .double(Double(bitPattern: 0x7ff8_0000_0000_0002)),
            .bytes(Data([7])), .string("7"), .ints([7]), .longs([7]), .list(type: 1, []), .list(type: 4, []),
            .list(type: 3, [.int(1), .int(2)]), .list(type: 3, [.int(2), .int(1)]), .compound([:]),
        ]
        let dictionary = Dictionary(uniqueKeysWithValues: values.enumerated().map { ($0.element, $0.offset) })
        XCTAssertEqual(dictionary.count, values.count)
        for (index, value) in values.enumerated() { XCTAssertEqual(dictionary[value], index) }
    }

    func testCompoundOrderDoesNotChangeExactEquality() {
        let first = NBT.compound(["z": .long(7), "\u{e9}": .list(type: 8, [.string("\u{e9}"), .string("kept")])])
        var fields: [String: NBT] = [:]
        fields["\u{e9}"] = .list(type: 8, [.string("\u{e9}"), .string("kept")])
        fields["z"] = .long(7)
        let second = NBT.compound(fields)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        XCTAssertEqual([first: 42][second], 42)
    }

    func testDeepCompoundsAndListsHashWithoutRecursiveTraversal() {
        var value = NBT.long(91)
        for depth in 0..<512 {
            value = depth % 2 == 0 ? .compound(["next": value]) : .list(type: value.tag, [value])
        }
        XCTAssertEqual(value.hashValue, value.hashValue)
        XCTAssertEqual(Set([value, value]).count, 1)
    }
}
