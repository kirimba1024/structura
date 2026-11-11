import Formats
import Foundation
import WorldModel
import XCTest

final class BinaryInputTests: XCTestCase {
    func testAllIntegerWidthsAndByteOrdersAtEveryAlignment() throws {
        let bytes: [UInt8] = [0x81, 0xfe, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd]
        for offset in 0..<8 {
            for little in [false, true] {
                var input = BinaryInput(Data(repeating: 0, count: offset) + Data(bytes), littleEndian: little)
                _ = try input.take(offset)
                XCTAssertEqual(try input.u8(), 0x81)
                input.offset = offset
                XCTAssertEqual(try input.u16(), little ? 0xfe81 : 0x81fe)
                XCTAssertEqual(input.offset, offset + 2)
                input.offset = offset
                XCTAssertEqual(try input.u32(), little ? 0x4523_fe81 : 0x81fe_2345)
                XCTAssertEqual(input.offset, offset + 4)
                input.offset = offset
                XCTAssertEqual(try input.u64(), little ? 0xcdab_8967_4523_fe81 : 0x81fe_2345_6789_abcd)
                XCTAssertEqual(input.offset, offset + 8)
                XCTAssertEqual(input.remaining, 0)
            }
        }
    }

    func testTruncatedIntegersNeverReadPastTheBufferOrAdvanceTheOffset() throws {
        let reads: [(Int, (inout BinaryInput) throws -> Void)] = [
            (1, { _ = try $0.u8() }), (2, { _ = try $0.u16() }), (4, { _ = try $0.u32() }), (8, { _ = try $0.u64() }),
        ]
        for (width, read) in reads {
            for available in 0..<width {
                for little in [false, true] {
                    var input = BinaryInput(Data(repeating: 0xff, count: available + 1), littleEndian: little)
                    _ = try input.take(1)
                    XCTAssertThrowsError(try read(&input)) {
                        guard case WorldError.truncatedBinaryData(let offset) = $0 else { return XCTFail("Unexpected error: \($0)") }
                        XCTAssertEqual(offset, 1)
                        XCTAssertEqual($0.localizedDescription, "Truncated binary data at byte 1")
                    }
                    XCTAssertEqual(input.offset, 1)
                    XCTAssertEqual(input.remaining, available)
                }
            }
        }
    }
}
