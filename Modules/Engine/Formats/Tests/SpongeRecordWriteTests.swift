import Formats
import Foundation
import WorldModel
import XCTest

final class SpongeRecordWriteTests: XCTestCase {
    private func pig(_ x: Double, id: Int32?) -> NBT {
        var fields: [String: NBT] = ["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(x), .double(0.25), .double(0.5)])]
        if let id { fields["UUID"] = .ints([0, 0, 0, id]) }
        return .compound(fields)
    }

    private func root(_ entities: [NBT]) throws -> NBT {
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(8, 2, 1), palette: [.air], indices: Array(repeating: 0, count: 16), objects: [], entities: entities)
        return try XCTUnwrap(StructureFormat.root(value, spongeVersion: 3)["Schematic"])
    }

    private func adding(_ value: NBT, to root: NBT, index: Int) throws -> NBT {
        let path = NBTPath(components: [.key("Entities"), .index(index)])
        guard case .compound(var fields)? = path.value(in: root) else { throw WorldError.invalid("Missing entity record") }
        fields["Foreign"] = value
        fields["nbt"] = .short(123)
        return try path.replacing(in: root, with: .compound(fields))
    }

    func testForeignMetadataFollowsUUIDAcrossMovesAndNewOccupants() throws {
        let first = pig(0.5, id: 1)
        let second = pig(1.5, id: 2)
        let foreign: NBT = .compound(["Exact": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []), "Bytes": .bytes(Data([0, 255]))])
        var original = try adding(foreign, to: root([first, second]), index: 0)
        original = try adding(.long(202), to: original, index: 1)
        let generated = try root([pig(0.5, id: 3), pig(4.5, id: 1), second])
        let saved = try SpongeRecordWrite.preserving(generated, from: original, offset: .zero)
        let entries = saved["Entities"]!.items
        XCTAssertNil(entries[0]["Foreign"])
        XCTAssertEqual(entries[1]["Foreign"], foreign)
        XCTAssertEqual(entries[1]["nbt"], .short(123))
        XCTAssertEqual(entries[2]["Foreign"], .long(202))
        XCTAssertEqual(try StructureFormat.read(.compound(["Schematic": saved])).entities, [pig(0.5, id: 3), pig(4.5, id: 1), second])
    }

    func testDeletedUUIDDoesNotDonateMetadataToItsReplacement() throws {
        let original = try adding(.long(42), to: root([pig(0.5, id: 1)]), index: 0)
        let saved = try SpongeRecordWrite.preserving(root([pig(0.5, id: 2)]), from: original, offset: .zero)
        XCTAssertNil(saved["Entities"]?.items.first?["Foreign"])
        XCTAssertNil(saved["Entities"]?.items.first?["nbt"])
    }

    func testAmbiguousAnonymousMovesRefuseInsteadOfDroppingRecordFields() throws {
        let original = try adding(.long(42), to: root([pig(0.5, id: nil), pig(1.5, id: nil)]), index: 0)
        XCTAssertThrowsError(try SpongeRecordWrite.preserving(root([pig(4.5, id: nil), pig(5.5, id: nil)]), from: original, offset: .zero)) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous"))
        }
    }

    func testGrowingOriginPreservesTheSameEntityRecord() throws {
        let original = try adding(.long(42), to: root([pig(0.5, id: 1)]), index: 0)
        let saved = try SpongeRecordWrite.preserving(root([pig(1.5, id: 1)]), from: original, offset: SIMD3(1, 0, 0))
        XCTAssertEqual(saved["Entities"]?.items.first?["Foreign"], .long(42))
        XCTAssertEqual(saved["Entities"]?.items.first?["Pos"]?.items.first, .double(1.5))
    }
}
