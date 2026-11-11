import Formats
import Synchronization
import WorldModel
import XCTest

final class NBTListRecordsTests: XCTestCase {
    func testRawRecordsKeepOriginalFieldOrderRootNameAndNaNPayload() throws {
        let first = record(id: "mod:broken", nan: 0x7ff8_0000_0000_0065)
        let second = record(id: "minecraft:pig", nan: 0x7ff8_0000_0000_0101)
        let bytes = document([first, second])
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Entities"]))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.elementType, 10)
        XCTAssertEqual(try list.record(0), first)
        XCTAssertEqual(try list.record(1), second)
        XCTAssertEqual(try list.replacing(with: [first, second]), bytes)
        XCTAssertEqual(try list.replacing(with: [second]), document([second]))
        XCTAssertThrowsError(try list.record(-1))
        XCTAssertThrowsError(try list.record(2))
        let prefixed = Data([7, 7]) + bytes
        let sliced = try XCTUnwrap(NBTListRecords.read(prefixed.dropFirst(2), at: ["Entities"]))
        XCTAssertEqual(try sliced.record(0), first)
        XCTAssertEqual(try sliced.replacing(with: [first]), document([first]))
        var reader = NBTReader(bytes)
        let root = try reader.read()
        guard case .double(let value)? = root["Entities"]?.items.first?["number"] else { return XCTFail("Expected a double") }
        XCTAssertEqual(value.bitPattern, 0x7ff8_0000_0000_0065)
    }

    func testNestedLegacyListPreservesEveryByteOutsideTheRecordPayload() throws {
        let first = record(id: "mod:one", nan: 0x7ff8_0000_0000_0001)
        let second = record(id: "mod:two", nan: 0x7ff8_0000_0000_0002)
        let bytes = document([first, second], legacy: true)
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Level", "TileEntities"]))
        XCTAssertEqual(try list.replacing(with: [first]), document([first], legacy: true))
        XCTAssertEqual(try list.replacing(with: []), document([], legacy: true))
        XCTAssertNil(try NBTListRecords.read(bytes, at: ["block_entities"]))
        XCTAssertNil(try NBTListRecords.read(bytes, at: ["Level", "missing"]))
    }

    func testAbsentAndPresentEmptyListsRemainDifferent() throws {
        let bytes = document([])
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Entities"]))
        XCTAssertEqual(list.count, 0)
        XCTAssertEqual(list.elementType, 10)
        XCTAssertEqual(try list.replacing(with: []), bytes)
        XCTAssertNil(try NBTListRecords.read(bytes, at: ["missing"]))
        var empty = bytes
        let element = bytes.count - 6
        empty[element] = 0
        let unspecified = try XCTUnwrap(NBTListRecords.read(empty, at: ["Entities"]))
        XCTAssertEqual(try unspecified.replacing(with: []), empty)
        let raw = record(id: "minecraft:pig", nan: 0x7ff8_0000_0000_0001)
        XCTAssertThrowsError(try unspecified.replacing(with: [raw]))
        XCTAssertEqual(try unspecified.replacing(with: [raw], elementType: 10), document([raw]))
    }

    func testTwentyThousandRecordsCanBeAddressedAndRemovedWithoutChangingTheirNeighbors() throws {
        let raw = record(id: "minecraft:item", nan: 0x7ff8_0000_0000_0022)
        let bytes = document(Array(repeating: raw, count: 20_000))
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Entities"]))
        XCTAssertEqual(list.count, 20_000)
        XCTAssertEqual(try list.record(19_999), raw)
        let remaining = try (0..<list.count).filter { $0 != 10_000 }.map { try list.record($0) }
        let saved = try list.replacing(with: remaining)
        XCTAssertEqual(saved, document(Array(repeating: raw, count: 19_999)))
        XCTAssertEqual(try XCTUnwrap(NBTListRecords.read(saved, at: ["Entities"])).count, 19_999)
    }

    func testDeepRecordAndLittleEndianListRoundTripWithoutRecursiveTraversal() throws {
        var nested = NBT.compound(["foreign": .short(17)])
        for _ in 0..<300 { nested = .compound(["nested": nested]) }
        let root = NBT.compound(["Entities": .list(type: 10, [nested]), "untouched": .long(44)])
        for littleEndian in [false, true] {
            let bytes = try NBTWriter.encode(root, littleEndian: littleEndian)
            let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Entities"], littleEndian: littleEndian))
            XCTAssertEqual(list.count, 1)
            XCTAssertEqual(try list.replacing(with: [list.record(0)]), bytes)
            var reader = NBTReader(try list.replacing(with: []), littleEndian: littleEndian)
            XCTAssertEqual(try reader.read(), .compound(["Entities": .list(type: 10, []), "untouched": .long(44)]))
        }
    }

    func testTruncationTrailingBytesWrongTypesAndMalformedReplacementAreRejected() throws {
        let raw = record(id: "minecraft:pig", nan: 0x7ff8_0000_0000_0001)
        let bytes = document([raw])
        for malformed in [Data(bytes.dropLast()), bytes + Data([0]), Data([10, 0, 0, 9, 0, 1, 65, 13, 0, 0, 0, 1, 0])] {
            XCTAssertThrowsError(try NBTListRecords.read(malformed, at: ["Entities"]))
        }
        let wrong = try NBTWriter.encode(.compound(["Entities": .int(1)]))
        XCTAssertThrowsError(try NBTListRecords.read(wrong, at: ["Entities"]))
        XCTAssertThrowsError(try NBTListRecords.read(wrong, at: ["Entities", "nested"]))
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Entities"]))
        for malformed in [Data(raw.dropLast()), raw + Data([0]), Data([13, 0])] {
            XCTAssertThrowsError(try list.replacing(with: [malformed]))
        }
        XCTAssertThrowsError(try NBTListRecords.read(bytes, at: []))
    }

    func testDeepCompoundPathUsesAnExplicitStackAndKeepsTheDepthLimit() throws {
        var root = NBT.compound(["Entities": .list(type: 10, [.compound(["foreign": .short(17)])])])
        for _ in 0..<300 { root = .compound(["nested": root]) }
        let bytes = try NBTWriter.encode(root)
        let path = Array(repeating: "nested", count: 300) + ["Entities"]
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: path))
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(try list.replacing(with: [list.record(0)]), bytes)
        XCTAssertThrowsError(try NBTListRecords.read(bytes, at: Array(repeating: "nested", count: 512)))
    }

    func testCancellationStopsRecordReadingAndReplacementBeforeReturningAResult() throws {
        let raw = record(id: "minecraft:pig", nan: 0x7ff8_0000_0000_0001)
        let bytes = document(Array(repeating: raw, count: 100))
        let count = Mutex(0)
        XCTAssertThrowsError(
            try NBTListRecords.read(
                bytes, at: ["Entities"],
                check: {
                    if count.withLock({
                        $0 += 1
                        return $0
                    }) == 8 {
                        throw CancellationError()
                    }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(count.withLock { $0 }, 8)
        let list = try XCTUnwrap(NBTListRecords.read(bytes, at: ["Entities"]))
        count.withLock { $0 = 0 }
        XCTAssertThrowsError(
            try list.replacing(
                with: Array(repeating: raw, count: 100),
                check: {
                    if count.withLock({
                        $0 += 1
                        return $0
                    }) == 8 {
                        throw CancellationError()
                    }
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(count.withLock { $0 }, 8)
        XCTAssertEqual(try list.record(0), raw)
    }

    private func record(id: String, nan: UInt64) -> Data {
        var bytes = Data([8])
        text("z", to: &bytes)
        text("last first", to: &bytes)
        bytes.append(6)
        text("number", to: &bytes)
        integer(nan, to: &bytes)
        bytes.append(8)
        text("id", to: &bytes)
        text(id, to: &bytes)
        bytes.append(0)
        return bytes
    }

    private func document(_ records: [Data], legacy: Bool = false) -> Data {
        var bytes = Data([10])
        text("original root", to: &bytes)
        bytes.append(4)
        text("foreign", to: &bytes)
        integer(UInt64(31), to: &bytes)
        if legacy {
            bytes.append(10)
            text("Level", to: &bytes)
        }
        bytes.append(9)
        text(legacy ? "TileEntities" : "Entities", to: &bytes)
        bytes.append(10)
        integer(UInt32(records.count), to: &bytes)
        for record in records { bytes.append(record) }
        if legacy { bytes.append(0) }
        bytes.append(0)
        return bytes
    }

    private func text(_ value: String, to bytes: inout Data) {
        integer(UInt16(value.utf8.count), to: &bytes)
        bytes.append(contentsOf: value.utf8)
    }

    private func integer<Value: FixedWidthInteger>(_ value: Value, to bytes: inout Data) {
        var value = value.bigEndian
        withUnsafeBytes(of: &value) { bytes.append(contentsOf: $0) }
    }
}
