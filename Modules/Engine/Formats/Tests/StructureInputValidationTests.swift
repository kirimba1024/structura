import Formats
import Foundation
import WorldModel
import XCTest

final class StructureInputValidationTests: XCTestCase {
    private let clipboard = BlockClipboard(
        dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
    private let invalidLists: [NBT] = [.string("unknown"), .compound([:]), .bytes(Data()), .list(type: 8, [.string("unknown")])]

    func testTextStructuresRejectMalformedBlockLists() throws {
        guard case .compound(var fields) = try StructureFormat.root(clipboard, spongeVersion: nil) else { return XCTFail() }
        for invalid in invalidLists {
            fields["blocks"] = invalid
            let loaded = try StructureFormat.load(Data(SNBT.encode(.compound(fields)).utf8), format: .snbt)
            XCTAssertThrowsError(try StructureFormat.read(loaded.root, blocks: loaded.blocks))
        }
    }

    func testSparseStructuresStillAllowAbsentAndEmptyBlockLists() throws {
        guard case .compound(var fields) = try StructureFormat.root(clipboard, spongeVersion: nil) else { return XCTFail() }
        for blocks: NBT? in [nil, .list(type: 0, []), .list(type: 10, [])] {
            fields["blocks"] = blocks
            XCTAssertEqual(try StructureFormat.read(.compound(fields)).indices, [BlockClipboard.omitted])
        }
        XCTAssertEqual(try StructureFormat.read(StructureFormat.root(clipboard, spongeVersion: nil)).indices, clipboard.indices)
    }

    func testEverySpongeVersionRejectsMalformedBlockEntityLists() throws {
        for version in [1, 2, 3] {
            let root = try StructureFormat.root(clipboard, spongeVersion: version)
            guard case .compound(var fields) = root["Schematic"] ?? root else { return XCTFail() }
            for invalid in invalidLists {
                if version == 3 {
                    guard case .compound(var blocks)? = fields["Blocks"] else { return XCTFail() }
                    blocks["BlockEntities"] = invalid
                    fields["Blocks"] = .compound(blocks)
                } else {
                    fields[version == 1 ? "TileEntities" : "BlockEntities"] = invalid
                }
                let malformed = version == 3 ? NBT.compound(["Schematic": .compound(fields)]) : .compound(fields)
                XCTAssertThrowsError(try StructureFormat.read(malformed), "Sponge \(version)")
            }
            XCTAssertEqual(try StructureFormat.read(root).indices, clipboard.indices)
        }
    }

    func testLitematicMetadataCountsOnlyNonAirBlocks() throws {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 1, 1), palette: clipboard.palette + [.air], indices: [0, 1, 0, 1], objects: [])
        let root = try LitematicFormat.root(value)
        XCTAssertEqual(root["Metadata"]?["TotalBlocks"], .int(2))
        XCTAssertEqual(root["Metadata"]?["TotalVolume"], .int(4))
    }
}
