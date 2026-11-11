import Foundation
import WorldModel
import XCTest

@testable import Formats

final class NBTUnicodeRoundTripTests: XCTestCase {
    private let composed = "\u{e9}"
    private let decomposed = "e\u{301}"

    func testBinaryAndTextReadersKeepDistinctJavaNames() throws {
        let literal = Data([10, 0, 0, 1, 0, 2, 0xc3, 0xa9, 1, 1, 0, 3, 0x65, 0xcc, 0x81, 2, 0])
        var reader = NBTReader(literal)
        let value = try reader.read()
        XCTAssertEqual(value[composed], .byte(1))
        XCTAssertEqual(value[decomposed], .byte(2))
        var rewritten = NBTReader(try NBTWriter.encode(value))
        XCTAssertEqual(try rewritten.read(), value)
        let text = "{\"\(composed)\":1b,\"\(decomposed)\":2b}"
        XCTAssertEqual(try SNBT.decode(text), value)
        XCTAssertEqual(try SNBT.decode(SNBT.encode(value)), value)
        XCTAssertThrowsError(try SNBT.decode("{\"\(composed)\":1b,\"\(composed)\":2b}"))
    }

    func testStructureFastPathPreservesBothRootAndBlockRecordNames() throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [])
        guard case .compound(var fields) = try StructureFormat.root(value, spongeVersion: nil),
            case .compound(var block)? = fields["blocks"]?.items.first
        else { return XCTFail("Invalid fixture") }
        fields[composed] = .long(1)
        fields[decomposed] = .short(2)
        block[composed] = .byte(3)
        block[decomposed] = .int(4)
        fields["blocks"] = .list(type: 10, [.compound(block)])
        let expected = NBT.compound(fields)
        var reader = NBTReader(try NBTWriter.encode(expected))
        let decoded = try reader.readStructure()
        XCTAssertEqual(StructureFormat.fullRoot(decoded.root, blocks: decoded.blocks), expected)
    }

    func testTypedEmptyListsAreRestoredByExactFieldName() throws {
        var fields = NBTCompound()
        fields[composed] = .list(type: 4, [])
        fields[decomposed] = .list(type: 2, [])
        let original = NBT.compound(fields)
        let edited = try SNBT.decode(SNBT.encode(original))
        let restored = try NBTTypePreservation.restore(edited, from: original)
        XCTAssertEqual(restored[composed], .list(type: 4, []))
        XCTAssertEqual(restored[decomposed], .list(type: 2, []))
    }

    func testRecordRangesMatchTheExactRequestedFieldName() throws {
        var fields = NBTCompound()
        fields[composed] = .list(type: 10, [.compound(["value": .byte(1)])])
        fields[decomposed] = .list(type: 10, [.compound(["value": .byte(2)])])
        let data = try NBTWriter.encode(.compound(fields))
        var reader = NBTReader(data)
        let records = try XCTUnwrap(reader.readListRanges(at: [decomposed], check: {}))
        let range = try XCTUnwrap(records.records.first)
        var record = NBTReader(Data([10, 0, 0]) + data.subdata(in: range))
        XCTAssertEqual(try record.read()["value"], .byte(2))
    }

    func testNamedLitematicRegionDoesNotIncludeItsCanonicalVariant() throws {
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [])
        guard case .compound(var fields) = try LitematicFormat.root(value),
            let original = fields["Regions"]?["Selection"], case .compound(var second) = original
        else { return XCTFail("Invalid fixture") }
        second["Position"] = .compound(["x": .int(4), "y": .int(0), "z": .int(0)])
        var regions = NBTCompound()
        regions[composed] = original
        regions[decomposed] = .compound(second)
        fields["Regions"] = .compound(regions)
        let selected = try LitematicFormat.regions(.compound(fields), named: decomposed)
        XCTAssertEqual(selected.count, 1)
        XCTAssertEqual(selected.first?.position, SIMD3(4, 0, 0))
        XCTAssertTrue(try XCTUnwrap(selected.first?.name).utf8.elementsEqual(decomposed.utf8))
    }
}
