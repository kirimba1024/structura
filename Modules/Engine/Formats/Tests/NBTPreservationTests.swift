import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class NBTPreservationTests: XCTestCase {
    func testIntegerAccessPreservesEveryLongBitAndRejectsUnrepresentableNumbers() {
        for value: Int64 in [Int64.min, Int64.max, 9_007_199_254_740_993, -9_007_199_254_740_993] {
            XCTAssertEqual(NBT.long(value).integer, Int(value))
        }
        XCTAssertNil(NBT.double(.infinity).integer)
        XCTAssertNil(NBT.double(.nan).integer)
        XCTAssertNil(NBT.double(1e19).integer)
        XCTAssertNil(NBT.double(1.5).integer)
    }

    func testModifiedUTF8SurrogatePairsRoundTripAndUnpairedUnitsAreRejected() throws {
        let original: NBT = .compound(["name": .string("🐈\u{0}𝄞")])
        let bytes = try NBTWriter.encode(original)
        var reader = NBTReader(bytes)
        XCTAssertEqual(try reader.read(), original)
        for raw: [UInt8] in [[0xed, 0xa0, 0x80], [0xed, 0xb0, 0x80], [0xed, 0xa0, 0x80, 0x61]] {
            let source = Data([10, 0, 0, 8, 0, 1, 0x73, 0, UInt8(raw.count)] + raw + [0])
            var invalid = NBTReader(source)
            XCTAssertThrowsError(try invalid.read()) { XCTAssertTrue($0.localizedDescription.contains("surrogate")) }
        }
    }

    func testSNBTParsingChecksCancellationInsideLargeLists() throws {
        let text = "{values:[" + Array(repeating: "1L", count: 10_000).joined(separator: ",") + "]}"
        var checks = 0
        XCTAssertThrowsError(
            try SNBT.decode(
                text,
                check: {
                    checks += 1
                    if checks == 8 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 8)
    }
}
