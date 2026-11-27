import Document
import FileIO
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

final class HeightmapBoundaryTests: XCTestCase {
    private let address = ColumnAddress(x: -3, z: 7)

    func testInvalidOriginsKeepHealthyTerrainAndLightAndReportTheHeightmapFailure() throws {
        let invalid: [NBT] = [
            .long(.min), .long(.max), .long(Int64.max / 16), .long(Int64.max / 16 + 1), .long(Int64.min / 16),
            .long((Int64.max - 511) / 16 + 1), .int(-129), .int(128), .string("-4"), .double(-4.25),
            .float(.nan), .double(.infinity), .compound([:]), .ints([0]),
        ]
        for version in [2230, 3955] {
            let healthy = try read(root(version: version))
            for origin in invalid {
                let column = try read(root(version: version, origin: origin))
                let issue = try XCTUnwrap(column.motionBlockingIssue)
                XCTAssertTrue(issue.contains("Chunk -3, 7"), issue)
                XCTAssertTrue(issue.contains("yPos"), issue)
                XCTAssertNil(column.motionBlocking)
                XCTAssertNil(column.minimumY)
                XCTAssertEqual(column.sections, healthy.sections)
                XCTAssertEqual(column.light, healthy.light)
                XCTAssertEqual(column.entities, healthy.entities)
                XCTAssertEqual(column.blockEntities, healthy.blockEntities)
                XCTAssertEqual(column.biomes, healthy.biomes)
                XCTAssertEqual(column.byteCount, healthy.byteCount - 256 * 8 + issue.utf8.count + 32)
            }
        }
    }

    func testExactNumericOriginsAndSupportedBoundariesKeepDenseAndPaddedHeights() throws {
        let origins: [(NBT, Int)] = [
            (.byte(-4), -64), (.short(-4), -64), (.int(-4), -64), (.long(-4), -64), (.float(-4), -64), (.double(-4), -64),
            (.int(-128), -2048), (.int(127), 2032),
        ]
        for version in [2230, 3955] {
            for (origin, expected) in origins {
                let column = try read(root(version: version, origin: origin))
                XCTAssertEqual(column.motionBlocking, Array(repeating: expected, count: 256))
                XCTAssertEqual(column.minimumY, expected)
                XCTAssertNil(column.motionBlockingIssue)
            }
            var input = root(version: version, origin: .int(127))
            var words = [UInt64](repeating: 0, count: version < 2529 ? 36 : 37)
            words[0] = 16
            input = try NBTPath("Heightmaps.MOTION_BLOCKING").replacing(in: input, with: .longs(words))
            let upper = try read(input)
            XCTAssertEqual(upper.motionBlocking?.first, CoordinateLimits.height.upperBound)
            XCTAssertNil(upper.motionBlockingIssue)
            words[0] = 17
            input = try NBTPath("Heightmaps.MOTION_BLOCKING").replacing(in: input, with: .longs(words))
            let outside = try read(input)
            XCTAssertNil(outside.motionBlocking)
            XCTAssertTrue(outside.motionBlockingIssue?.contains("supported world height") == true)
        }
        XCTAssertEqual(try read(root(version: 2230, origin: nil)).motionBlocking, Array(repeating: 0, count: 256))
        let absent = try read(root(origin: nil))
        XCTAssertNil(absent.motionBlocking)
        XCTAssertNil(absent.motionBlockingIssue)
        XCTAssertNil(absent.minimumY)
        XCTAssertEqual(try read(root(version: 2230, origin: nil)).minimumY, 0)
    }

    func testNativeFloorSurvivesMissingHeightmapSparseSectionsCodableAndBlockEdits() throws {
        let native = try read(root())
        guard case .compound(var input) = root() else { return XCTFail("Expected native chunk compound") }
        input["Heightmaps"] = nil
        let column = try read(.compound(input))
        XCTAssertNil(column.motionBlocking)
        XCTAssertEqual(column.sections.keys.min(), 0)
        XCTAssertEqual(column.minimumY, -64)
        let encoded = try JSONEncoder().encode(column)
        XCTAssertEqual(try JSONDecoder().decode(ChunkColumn.self, from: encoded), column)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy["minimumY"] = nil
        let restored = try JSONDecoder().decode(ChunkColumn.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(restored.minimumY)
        XCTAssertEqual(restored.sections, column.sections)
        var view = DocumentView()
        let before = try XCTUnwrap(native.sections[0])
        let after = SectionPage(y: 0, palette: [.air], indices: Array(repeating: 0, count: 4096))
        view.pages[address] = [0: PagePatch(page: after, removedObjects: [], changedCells: after.differences(from: before))]
        XCTAssertNil(view.column(native).motionBlocking)
        XCTAssertEqual(view.column(native).minimumY, -64)
        view.pages.removeAll()
        XCTAssertEqual(view.column(native).motionBlocking, native.motionBlocking)
        XCTAssertEqual(view.column(native).minimumY, -64)
    }

    func testTypedWarningSurvivesCodableMetadataViewsAndUndoWhileChangedBlocksDropTheStaleMap() throws {
        let column = try read(root(origin: .long(.max)))
        let issue = try XCTUnwrap(column.motionBlockingIssue)
        let encoded = try JSONEncoder().encode(column)
        XCTAssertEqual(try JSONDecoder().decode(ChunkColumn.self, from: encoded), column)
        var view = DocumentView()
        view.entities[address] = []
        XCTAssertEqual(view.column(column).motionBlockingIssue, issue)
        let original = try XCTUnwrap(column.sections[0])
        var indices = Array(original.indices)
        indices[0] = 1
        let changed = SectionPage(y: 0, palette: original.palette + [.air], indices: indices)
        view.pages[address] = [0: PagePatch(page: changed, removedObjects: [], changedCells: changed.differences(from: original))]
        XCTAssertNil(view.column(column).motionBlocking)
        XCTAssertNil(view.column(column).motionBlockingIssue)
        view.pages.removeAll()
        XCTAssertEqual(view.column(column).motionBlockingIssue, issue)
        XCTAssertEqual(column.sections[0], original)
    }

    func testMalformedOriginDecodesOnAWorkerWithoutChangingTheRawSource() async throws {
        for origin in [NBT.long(.min), .long(.max)] {
            let input = root(origin: origin)
            let bytes = try NBTWriter.encode(input)
            let source = ChunkSource(compression: 3, payload: bytes)
            let point = address
            let column = try await Task.detached { try AnvilReader.decode(source, address: point) }.value
            XCTAssertNil(column.motionBlocking)
            XCTAssertNotNil(column.motionBlockingIssue)
            XCTAssertEqual(column.sections[0]?.palette.first?.name, "minecraft:stone")
            XCTAssertEqual(source.payload, bytes)
            var reader = NBTReader(bytes)
            XCTAssertEqual(try reader.read(), input)
        }
    }

    private func read(_ root: NBT) throws -> ChunkColumn {
        try AnvilReader.column(root, address: address, sourceBytes: 100, fingerprint: 7)
    }

    private func root(version: Int = 3955, origin: NBT? = .int(-4)) -> NBT {
        var fields: [String: NBT] = [
            "DataVersion": .int(Int32(version)), "xPos": .int(Int32(address.x)), "zPos": .int(Int32(address.z)), "isLightOn": .byte(1),
            "Heightmaps": .compound(["MOTION_BLOCKING": .longs(Array(repeating: 0, count: version < 2529 ? 36 : 37))]),
            "sections": .list(
                type: 10,
                [
                    .compound([
                        "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:stone")])])]),
                        "SkyLight": .bytes(Data(repeating: 0x72, count: 2048)), "BlockLight": .bytes(Data(repeating: 0xe3, count: 2048)),
                    ])
                ]),
            "Foreign": .compound(["large": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])]),
        ]
        fields["yPos"] = origin
        return .compound(NBTCompound(fields))
    }
}
