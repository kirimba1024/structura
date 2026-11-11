import Formats
import Foundation
import WorldModel
import XCTest

final class LegacyNBTRecoveryTests: XCTestCase {
    func testByteArraysStillRespectTheOverallWriteBudget() throws {
        let data = Data(repeating: 123, count: 8 << 20)
        let root = NBT.compound(Dictionary(uniqueKeysWithValues: (0..<8).map { ("Data\($0)", NBT.bytes(data)) }))
        XCTAssertThrowsError(try NBTWriter.encode(root))
    }
    func testBytePayloadBudgetIsSeparateFromNodeBudget() throws {
        let value = NBT.compound(["Data": .bytes(Data(repeating: 123, count: 8_388_609))])
        let bytes = try NBTWriter.encode(value)
        var reader = NBTReader(bytes)
        XCTAssertEqual(try reader.read(), value)
        var truncated = NBTReader(bytes.dropLast(2))
        XCTAssertThrowsError(try truncated.read())
    }

    func testOnlyLegacyAlphaPreservesEveryRepeatedUnnamedTypedValue() throws {
        let first = try tag("", .int(3))
        let second = try tag("", .list(type: 5, [.float(0.085)]))
        let third = try tag("", .byte(1))
        let nested = Data([10, 0, 6]) + Data("nested".utf8) + first + second + third + Data([0])
        let alpha = Data([10, 0, 0]) + (try tag("Materials", .string("Alpha"))) + nested + Data([0])
        var strict = NBTReader(alpha)
        XCTAssertThrowsError(try strict.read())
        let result = try StructureFormat.load(alpha, format: .nbt).root
        let records = try XCTUnwrap(result["nested"]?["StructuraUnnamedFields"]?.items)
        XCTAssertEqual(records.compactMap { $0["Value"] }, [.int(3), .list(type: 5, [.float(0.085)]), .byte(1)])
        XCTAssertNil(result["nested"]?[""])
        var reread = NBTReader(try NBTWriter.encode(result))
        XCTAssertEqual(try reread.read(), result)
        let other = Data([10, 0, 0]) + nested + Data([0])
        XCTAssertThrowsError(try StructureFormat.load(other, format: .nbt))
        let named = Data([10, 0, 0]) + (try tag("Materials", .string("Alpha"))) + (try tag("same", .int(1))) + (try tag("same", .int(2))) + Data([0])
        XCTAssertThrowsError(try StructureFormat.load(named, format: .nbt))
    }

    private func tag(_ name: String, _ value: NBT) throws -> Data {
        Data(try NBTWriter.encode(.compound([name: value])).dropFirst(3).dropLast())
    }
}
