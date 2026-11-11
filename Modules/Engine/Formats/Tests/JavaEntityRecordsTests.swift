import Formats
import WorldModel
import XCTest

final class JavaEntityRecordsTests: XCTestCase {
    private func record(_ x: Double, uuid: Int32? = nil, tag: Int64? = nil, name: String = "minecraft:pig") -> NBT {
        var node: [String: NBT] = ["id": .string(name)]
        if let uuid { node["UUID"] = .ints([0, 0, 0, uuid]) }
        var wrapper: [String: NBT] = [
            "nbt": .compound(node), "pos": .list(type: 6, [.double(x), .double(0), .double(0.5)]),
            "blockPos": .list(type: 3, [.int(Int32(x.rounded(.down))), .int(0), .int(0)]),
        ]
        if let tag {
            wrapper["test:tag"] = .long(tag)
            wrapper["test:empty"] = .list(type: 4, [])
        }
        return .compound(wrapper)
    }

    private func root(_ records: [NBT]) -> NBT { .compound(["DataVersion": .int(3955), "entities": .list(type: 10, records)]) }

    func testLaterIdentityKeepsItsMetadataWhenANewEntityOccupiesItsOldPosition() throws {
        let original = root([record(1.5, uuid: 1, tag: 101)])
        for fresh in [[record(1.5, uuid: 2), record(5.5, uuid: 1)], [record(5.5, uuid: 1), record(1.5, uuid: 2)]] {
            let result = try JavaEntityRecords.preserving(root(fresh), from: original, offset: .zero)["entities"]!.items
            for value in result {
                XCTAssertEqual(value["test:tag"], value["nbt"]?["UUID"] == .ints([0, 0, 0, 1]) ? .long(101) : nil)
            }
        }
    }

    func testExactMatchesAreReservedBeforeAnEarlierPositionFallback() throws {
        let original = root([record(1.5, tag: 101), record(2.5, tag: 202)])
        let result = try JavaEntityRecords.preserving(root([record(1.5, uuid: 2), record(1.5)]), from: original, offset: .zero)["entities"]!.items
        XCTAssertEqual(result[0]["test:tag"], .long(202))
        XCTAssertEqual(result[1]["test:tag"], .long(101))
    }

    func testDuplicateExactRecordsKeepTheirOriginalOrderAndNBTTypes() throws {
        let original = root([record(1.5, tag: 9_007_199_254_740_993), record(1.5, tag: 202)])
        let result = try JavaEntityRecords.preserving(root([record(1.5), record(1.5)]), from: original, offset: .zero)["entities"]!.items
        XCTAssertEqual(result.map { $0["test:tag"] }, [.long(9_007_199_254_740_993), .long(202)])
        XCTAssertTrue(result.allSatisfy { $0["test:empty"] == .list(type: 4, []) })
    }

    func testReorderedTranslatedRecordsAndUniqueTypeFallbackPreserveMetadata() throws {
        let original = root([record(-5.5, uuid: 1, tag: 101), record(2.5, tag: 202, name: "minecraft:cow")])
        let generated = root([record(8.5, name: "minecraft:cow"), record(-3.5, uuid: 1)])
        let result = try JavaEntityRecords.preserving(generated, from: original, offset: SIMD3(2, 0, 0))["entities"]!.items
        XCTAssertEqual(result.map { $0["test:tag"] }, [.long(202), .long(101)])
        XCTAssertEqual(result.map { $0["pos"] }, generated["entities"]!.items.map { $0["pos"] })
    }

    func testAmbiguousEditsRefuseAndUnrelatedTypesRemainUnannotated() throws {
        let original = root([record(1.5, tag: 101), record(2.5, tag: 202)])
        XCTAssertThrowsError(try JavaEntityRecords.preserving(root([record(5.5), record(6.5)]), from: original, offset: .zero)) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous"))
        }
        let generated = root([record(1.5, name: "minecraft:cow")])
        XCTAssertEqual(try JavaEntityRecords.preserving(generated, from: original, offset: .zero), generated)
    }

    func testInvalidPositionsRemainErrorsEvenAlongTheExactMatchPath() throws {
        let original = root([record(1.5, uuid: 1, tag: 101)])
        var invalid = record(1.5, uuid: 1)
        if case .compound(var fields) = invalid {
            fields["pos"] = .list(type: 6, [.double(.nan), .double(0), .double(0)])
            invalid = .compound(fields)
        }
        XCTAssertThrowsError(try JavaEntityRecords.preserving(root([invalid]), from: original, offset: .zero))
    }
}
