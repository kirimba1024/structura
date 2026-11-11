import Formats
import Foundation
import WorldModel
import XCTest

final class CompactStructureWriterTests: XCTestCase {
    func testCompactRecordsKeepExactFieldOrderForeignTypesAndOriginalValues() throws {
        var fields = NBTCompound()
        fields["é"] = .short(-7)
        fields["e\u{301}"] = .long(9_007_199_254_740_993)
        fields["Foreign"] = .compound([
            "byte": .byte(-1), "float": .float(Float(bitPattern: 0x7fc0_0042)), "double": .double(-0.0),
            "bytes": .bytes(Data([0, 127, 255])), "ints": .ints([.min, .max]), "longs": .longs([.max]),
            "empty": .list(type: 12, []), "name": .string("zero\0e\u{301}"),
        ])
        fields["blocks"] = .string("Replaced by compact records")
        let root = NBT.compound(fields)
        let extras = NBTCompound([
            "pos": .string("Original foreign position"), "state": .short(12), "Foreign": .list(type: 11, []),
        ])
        let blocks = StructureBlocks(
            positions: [-1, .min, .max, 0, 1, 2, 3, 4, 5, 99, 99, 99], states: [0, .max, -1], extras: [0: extras], emptyListType: 7)
        let expected = try NBTWriter.encode(StructureFormat.fullRoot(root, blocks: blocks))
        let encoded = try NBTWriter.encode(root, blocks: blocks)
        XCTAssertEqual(encoded, expected)
        var reader = NBTReader(encoded)
        let decoded = try reader.read()
        XCTAssertEqual(decoded["é"], .short(-7))
        XCTAssertEqual(decoded["e\u{301}"], .long(9_007_199_254_740_993))
        XCTAssertEqual(decoded["Foreign"], fields["Foreign"])
        XCTAssertEqual(blocks.extras[0]?["pos"], .string("Original foreign position"))
        XCTAssertEqual(root["blocks"], .string("Replaced by compact records"))
    }

    func testEmptyBlockListsKeepEverySupportedTagAndRejectUnknownTags() throws {
        let root = NBT.compound(["Foreign": .long(42)])
        for type: UInt8 in 0...12 {
            let blocks = StructureBlocks(emptyListType: type)
            let encoded = try NBTWriter.encode(root, blocks: blocks)
            XCTAssertEqual(encoded, try NBTWriter.encode(StructureFormat.fullRoot(root, blocks: blocks)))
            var reader = NBTReader(encoded)
            XCTAssertEqual(try reader.read()["blocks"], .list(type: type, []))
        }
        for type: UInt8 in [13, 255] {
            XCTAssertThrowsError(try NBTWriter.encode(root, blocks: StructureBlocks(emptyListType: type)))
        }
    }

    func testCompactExtrasUseTheSameDepthBoundaryAsTheFullTree() throws {
        for depth in [508, 509] {
            var value = NBT.long(7)
            for _ in 0..<depth { value = .compound(["next": value]) }
            let blocks = StructureBlocks(positions: [0, 0, 0], states: [0], extras: [0: NBTCompound(["Foreign": value])])
            let root = NBT.compound([:])
            if depth == 508 {
                XCTAssertEqual(try NBTWriter.encode(root, blocks: blocks), try NBTWriter.encode(StructureFormat.fullRoot(root, blocks: blocks)))
            } else {
                XCTAssertThrowsError(try NBTWriter.encode(root, blocks: blocks))
                XCTAssertThrowsError(try NBTWriter.encode(StructureFormat.fullRoot(root, blocks: blocks)))
            }
        }
    }

    func testNodeBudgetAccumulatesAcrossCompactRecords() {
        let leaf = NBT.list(type: 1, [NBT](repeating: .byte(1), count: 4096))
        let group = NBT.list(type: 9, [NBT](repeating: leaf, count: 512))
        let extras = Dictionary(uniqueKeysWithValues: (0..<4).map { ($0, NBTCompound(["Foreign": group])) })
        let blocks = StructureBlocks(positions: [Int32](repeating: 0, count: 12), states: [0, 0, 0, 0], extras: extras)
        let root = NBT.compound([:])
        XCTAssertThrowsError(try NBTWriter.encode(root, blocks: blocks)) { XCTAssertTrue($0.localizedDescription.contains("depth or size limit")) }
        XCTAssertThrowsError(try NBTWriter.encode(StructureFormat.fullRoot(root, blocks: blocks))) {
            XCTAssertTrue($0.localizedDescription.contains("depth or size limit"))
        }
    }

    func testInvalidPositionsAndNonCompoundRootsAreRejected() {
        let blocks = StructureBlocks(positions: [0, 0], states: [0])
        XCTAssertThrowsError(try NBTWriter.encode(.compound([:]), blocks: blocks))
        XCTAssertThrowsError(try NBTWriter.encode(.int(1), blocks: StructureBlocks()))
    }

    func testByteBudgetFailureKeepsThePreviousDestination() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Structura-CompactWriter-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appendingPathComponent("keep.nbt")
        let original = Data("Keep the previous destination".utf8)
        try original.write(to: output)
        let payload = Data(count: 16 << 20)
        let extras = Dictionary(uniqueKeysWithValues: (0..<4).map { ($0, NBTCompound(["ForeignPayload": .bytes(payload)])) })
        let blocks = StructureBlocks(positions: [Int32](repeating: 0, count: 12), states: [0, 0, 0, 0], extras: extras)
        let root = NBT.compound([:])
        XCTAssertThrowsError(try NBTWriter.encode(root, blocks: blocks))
        XCTAssertThrowsError(try NBTWriter.encode(StructureFormat.fullRoot(root, blocks: blocks)))
        XCTAssertThrowsError(try StructureFormat.writeRoot(root, blocks: blocks, to: output))
        XCTAssertEqual(try Data(contentsOf: output), original)
    }
}
