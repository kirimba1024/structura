import Formats
import WorldModel
import XCTest

final class NBTIdentityFollowupAuditTests: XCTestCase {
    func testUnchangedEntityOrderKeepsTypedLists() throws {
        let nodes = [entity(1, emptyType: 4), entity(2, emptyType: 8)]
        let original = root(nodes)
        let parsed = try SNBT.decode(SNBT.encode(original))
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), original)
    }

    func testReorderedEntityUUIDsKeepTheirOwnEmptyListTypes() throws {
        let first = entity(1, emptyType: 4)
        let second = entity(2, emptyType: 8)
        let original = root([first, second])
        let desired = root([second, first])
        let parsed = try SNBT.decode(SNBT.encode(desired))
        let restored = try parsed.preservingEmptyListTypes(from: original)
        XCTAssertEqual(restored, desired, "Entity UUIDs survived, but their empty list types moved to the other entity")
    }

    func testRemovingAnEarlierEntityDoesNotChangeTheSurvivorsListType() throws {
        let first = entity(1, emptyType: 4)
        let second = entity(2, emptyType: 8)
        let original = root([first, second])
        let desired = root([second])
        let parsed = try SNBT.decode(SNBT.encode(desired))
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), desired)
    }

    func testReorderedPassengerUUIDsKeepTheirOwnEmptyListTypes() throws {
        let first = entity(1, emptyType: 4)
        let second = entity(2, emptyType: 8)
        let parent = entity(3, emptyType: 3)
        let path = NBTPath(components: [.key("Passengers")])
        guard case .compound(var fields) = parent else { return XCTFail() }
        fields["Passengers"] = .list(type: 10, [first, second])
        let original = NBT.compound(fields)
        let desired = try path.replacing(in: original, with: .list(type: 10, [second, first]))
        let parsed = try SNBT.decode(SNBT.encode(desired))
        XCTAssertEqual(try parsed.preservingEmptyListTypes(from: original), desired)
    }

    func testLegacyUUIDsKeepTheirOwnTypesAndNewUUIDDoesNotInheritDeletedTypes() throws {
        func legacy(_ number: Int32, emptyType: UInt8) -> NBT {
            guard case .compound(var fields) = entity(number, emptyType: emptyType) else { preconditionFailure() }
            fields.removeValue(forKey: "UUID")
            fields["UUIDMost"] = .long(0)
            fields["UUIDLeast"] = .long(Int64(number))
            return .compound(fields)
        }
        let first = legacy(1, emptyType: 4)
        let second = legacy(2, emptyType: 8)
        let original = root([first, second])
        let desired = root([second, first])
        XCTAssertEqual(try SNBT.decode(SNBT.encode(desired)).preservingEmptyListTypes(from: original), desired)
        let replacement = root([entity(3, emptyType: 0)])
        XCTAssertEqual(try replacement.preservingEmptyListTypes(from: original), replacement)
    }

    func testChangedDuplicateUUIDsRefuseAmbiguousTypedFields() throws {
        let first = entity(1, emptyType: 4)
        guard case .compound(var fields) = entity(1, emptyType: 8) else { return XCTFail() }
        fields["Pos"] = .list(type: 6, [.double(2), .double(0), .double(0.5)])
        let second = NBT.compound(fields)
        let original = root([first, second])
        let unchanged = try SNBT.decode(SNBT.encode(original))
        XCTAssertEqual(try unchanged.preservingEmptyListTypes(from: original), original)
        let changed = try SNBT.decode(SNBT.encode(root([second, first])))
        XCTAssertThrowsError(try changed.preservingEmptyListTypes(from: original))
    }

    func testAnonymousUniqueLocationsFollowReorderAndAmbiguousMovesRefuse() throws {
        func anonymous(_ number: Int32, emptyType: UInt8) -> NBT {
            guard case .compound(var fields) = entity(number, emptyType: emptyType) else { preconditionFailure() }
            fields.removeValue(forKey: "UUID")
            return .compound(fields)
        }
        let first = anonymous(1, emptyType: 4)
        let second = anonymous(2, emptyType: 8)
        let original = root([first, second])
        let desired = root([second, first])
        XCTAssertEqual(try SNBT.decode(SNBT.encode(desired)).preservingEmptyListTypes(from: original), desired)
        let moved = root([anonymous(4, emptyType: 0), anonymous(5, emptyType: 0)])
        XCTAssertThrowsError(try moved.preservingEmptyListTypes(from: original))
    }

    private func root(_ nodes: [NBT]) -> NBT { .compound(["Entities": .list(type: 10, nodes)]) }

    private func entity(_ uuid: Int32, emptyType: UInt8) -> NBT {
        .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, uuid]),
            "Pos": .list(type: 6, [.double(Double(uuid)), .double(0), .double(0.5)]),
            "mod:empty": .list(type: emptyType, []),
        ])
    }
}
