import Formats
import WorldModel
import XCTest

final class NBTDepthTests: XCTestCase {
    func testIndependentBinaryInputAt300And511LevelsRoundTripsInBothByteOrders() throws {
        for depth in [300, 511] {
            for littleEndian in [false, true] {
                let bytes = binary(depth: depth, littleEndian: littleEndian)
                var reader = NBTReader(bytes, littleEndian: littleEndian)
                let root = try reader.read()
                XCTAssertEqual(try NBTWriter.encode(root, littleEndian: littleEndian), bytes)
                let text = try SNBT.encode(root)
                XCTAssertEqual(try NBTWriter.encode(SNBT.decode(text), littleEndian: littleEndian), bytes)
            }
        }
    }

    func test512PayloadDepthIsRejectedByBinaryReadersWriterAndSNBT() throws {
        var node: NBT = .byte(7)
        for _ in 0..<512 { node = .compound(["v": node]) }
        XCTAssertThrowsError(try NBTWriter.encode(node)) { XCTAssertTrue($0.localizedDescription.contains("depth")) }
        for littleEndian in [false, true] {
            var reader = NBTReader(binary(depth: 512, littleEndian: littleEndian), littleEndian: littleEndian)
            XCTAssertThrowsError(try reader.read()) { XCTAssertTrue($0.localizedDescription.contains("nesting")) }
        }
        let text = String(repeating: "{v:", count: 512) + "7b" + String(repeating: "}", count: 512)
        XCTAssertThrowsError(try SNBT.decode(text)) { XCTAssertTrue($0.localizedDescription.contains("nesting")) }
    }

    func testDeepListsKeepScalarTypesAndTypedEmptyListsInBinaryAndSNBT() throws {
        let leaf: NBT = .compound(["long": .long(9_007_199_254_740_993), "empty": .list(type: 4, []), "bits": .longs([UInt64.max])])
        var node = leaf
        for _ in 0..<300 { node = .list(type: node.tag, [node]) }
        let root: NBT = .compound(["nested": node])
        let bytes = try NBTWriter.encode(root)
        var reader = NBTReader(bytes)
        XCTAssertEqual(try NBTWriter.encode(reader.read()), bytes)
        let parsed = try SNBT.decode(SNBT.encode(root)).preservingEmptyListTypes(from: root)
        XCTAssertEqual(try NBTWriter.encode(parsed), bytes)
    }

    func testDeepStructureExtrasUseTheSameDepthLimitAndCancellationStillRuns() throws {
        let text = String(repeating: "{v:", count: 300) + "7b" + String(repeating: "}", count: 300)
        var reader = NBTReader(binary(depth: 300, littleEndian: false))
        let result = try reader.readStructure()
        XCTAssertEqual(try NBTWriter.encode(result.root), binary(depth: 300, littleEndian: false))
        var checks = 0
        XCTAssertThrowsError(
            try SNBT.decode(
                text,
                check: {
                    checks += 1
                    if checks == 4 { throw CancellationError() }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 4)
    }

    private func binary(depth: Int, littleEndian: Bool) -> Data {
        var bytes = Data([10, 0, 0])
        for _ in 1..<depth { bytes.append(contentsOf: [10] + (littleEndian ? [1, 0] : [0, 1]) + [118]) }
        bytes.append(contentsOf: [1] + (littleEndian ? [1, 0] : [0, 1]) + [118, 7])
        bytes.append(Data(repeating: 0, count: depth))
        return bytes
    }
}
