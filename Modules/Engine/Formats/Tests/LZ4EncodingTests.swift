import Formats
import Foundation
import XCTest

final class LZ4EncodingTests: XCTestCase {
    func testRawFramesRoundTripAcrossBlockBoundaries() throws {
        for count in [0, 1, 65_535, 65_536, 65_537, 1_100_000] {
            let data = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 73) })
            let encoded = try LZ4Chunk.encode(data)
            XCTAssertEqual(try LZ4Chunk.decode(encoded), data)
            XCTAssertEqual(Array(encoded.prefix(9)), Array("LZ4Block".utf8) + [0x16])
            XCTAssertEqual(Array(encoded.suffix(21).suffix(12)), Array(repeating: 0, count: 12))
        }
    }

    func testEncodingRefusesFramesThatWouldExceedTheReaderLimit() throws {
        XCTAssertThrowsError(try LZ4Chunk.encode(Data(repeating: 1, count: 1), limit: 42))
        XCTAssertThrowsError(try LZ4Chunk.encode(Data(), limit: 20))
        XCTAssertEqual(try LZ4Chunk.decode(LZ4Chunk.encode(Data(), limit: 21), limit: 21), Data())
    }

    func testEncodingAcceptsADataSliceWithANonzeroStartIndex() throws {
        let slice = Data([9, 1, 2, 3, 8]).dropFirst().dropLast()
        XCTAssertEqual(try LZ4Chunk.decode(LZ4Chunk.encode(slice)), Data([1, 2, 3]))
    }
}
