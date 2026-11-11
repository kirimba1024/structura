import WorldModel
import XCTest

@testable import Formats

final class ItemStackSchemaTests: XCTestCase {
    func testItemIdentifierUsesItemLanguageAndKeepsUnknownNamespaces() throws {
        XCTAssertEqual(try ItemStackSchema.identifier("diamond"), "minecraft:diamond")
        XCTAssertEqual(try ItemStackSchema.identifier("example:part"), "example:part")
        for invalid in ["", "Bad ID", "minecraft:stone[axis=x]", "minecraft:stone[]"] {
            XCTAssertThrowsError(try ItemStackSchema.identifier(invalid)) {
                XCTAssertTrue($0.localizedDescription.lowercased().contains("item id"))
            }
        }
    }

    func testNewCountsUseVersionSchemaAndRetainUnknownFields() throws {
        for (version, key, expected) in [(3700, "Count", NBT.byte(7)), (3955, "count", NBT.int(7))] {
            var fields = NBTCompound(["id": .string("minecraft:stone"), "Unknown": .list(type: 8, [])])
            try ItemStackSchema(dataVersion: version).updateCount(7, in: &fields)
            XCTAssertEqual(fields[key], expected)
            XCTAssertEqual(fields["Unknown"], .list(type: 8, []))
            XCTAssertEqual(fields.count, 3)
        }
    }

    func testExistingCountTypeSurvivesVersionChangeAndOverflowFailsWithoutMutation() throws {
        var fields = NBTCompound(["Count": .byte(2), "Unknown": .long(42)])
        let schema = ItemStackSchema(dataVersion: 3955)
        try schema.updateCount(99, in: &fields)
        XCTAssertEqual(fields["Count"], .byte(99))
        XCTAssertNil(fields["count"])
        let before = fields
        XCTAssertThrowsError(try schema.updateCount(100, in: &fields))
        XCTAssertEqual(fields, before)
    }

    func testCountBoundariesFollowTheFormatAndRejectBeforeMutatingFields() throws {
        for (version, maximum) in [(3700, 127), (3836, 127), (3837, 99), (3955, 99), (4325, 99)] {
            let schema = ItemStackSchema(dataVersion: version)
            XCTAssertEqual(schema.maximumCount, maximum)
            var fields = NBTCompound(["id": .string("example:part"), "count": .short(1), "foreign": .list(type: 4, [])])
            for accepted in [1, maximum] {
                try schema.updateCount(accepted, in: &fields)
                XCTAssertEqual(fields["count"], .short(Int16(accepted)))
                XCTAssertEqual(fields["foreign"], .list(type: 4, []))
            }
            let before = fields
            for rejected in [-1, 0, maximum + 1, Int.max] {
                XCTAssertThrowsError(try schema.updateCount(rejected, in: &fields))
                XCTAssertEqual(fields, before)
            }
        }
    }

    func testMalformedPreferredCountDoesNotHideBehindLegacyCount() {
        let stack = NBT.compound(["count": .string("bad"), "Count": .byte(5)])
        XCTAssertEqual(ItemStackSchema.storedCountKey(in: stack), "count")
        XCTAssertNil(ItemStackSchema.countTag(in: stack)?.integer)
        XCTAssertNil(ItemStackSchema.countTag(in: nil))
    }
}
