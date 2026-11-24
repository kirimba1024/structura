import Foundation
import WorldModel
import XCTest

final class EntityPatchMatchingTests: XCTestCase {
    func testAddingTreesAllowsMissingParentAndPassengerUUIDsAndKeepsUnrelatedAnonymousRoots() throws {
        for mode in 0..<3 {
            let passenger = node("pig", x: 17.75, uuid: mode == 2 ? 2 : nil)
            let added = node("cow", x: 17.5, uuid: mode == 0 ? nil : 1, passengers: [passenger])
            let neighbor = node("horse", x: 18.5)
            let patch = EntityPatch(before: [], after: [added], scoped: true)
            let result = try patch.applying(to: [neighbor])
            XCTAssertEqual(result, [neighbor, added])
            XCTAssertEqual(result[1]["UUID"], added["UUID"])
            XCTAssertEqual(result[1]["Passengers"], added["Passengers"])
            XCTAssertEqual(result[0]["Foreign"], .long(9_007_199_254_740_993))
        }
    }

    func testScopedReplacementKeepsNamedOrderAndMatchesAnonymousTreesByExactData() throws {
        for identified in [false, true] {
            let old = node("cow", x: 1.5, uuid: identified ? 1 : nil)
            let updated = node("cow", x: 2.5, uuid: identified ? 1 : nil)
            let neighbor = node("horse", x: 5.5)
            let patch = EntityPatch(before: [old], after: [updated], scoped: true)
            let result = try patch.applying(to: [neighbor, old, neighbor])
            XCTAssertEqual(result, identified ? [neighbor, updated, neighbor] : [neighbor, neighbor, updated])
            XCTAssertEqual(try EntityPatch(before: [updated], after: [], scoped: true).applying(to: result), [neighbor, neighbor])
        }
    }

    func testAmbiguousAnonymousMatchesAndRepeatedAdditionsAreRefused() throws {
        let root = node("cow", x: 1.5)
        let moved = node("cow", x: 17.5)
        XCTAssertThrowsError(try EntityPatch(before: [root], after: [moved], scoped: true).applying(to: [root, root]))
        XCTAssertThrowsError(try EntityPatch(before: [], after: [root, root], scoped: true).applying(to: []))
        XCTAssertThrowsError(try EntityPatch(before: [], after: [root], scoped: true).applying(to: [root]))
        XCTAssertThrowsError(try EntityPatch(before: [root], after: [], scoped: false, selected: true).applying(to: [root, root]))
    }

    func testUUIDCollisionsInParentsAndPassengersRemainRefused() throws {
        let child = node("pig", x: 17.75, uuid: 2)
        let added = node("cow", x: 17.5, uuid: 1, passengers: [child])
        for existing in [node("horse", x: 18.5, uuid: 1), node("horse", x: 18.5, passengers: [child]), child] {
            XCTAssertThrowsError(try EntityPatch(before: [], after: [added], scoped: true).applying(to: [existing]))
        }
        let repeatedChild = node("cow", x: 1.5, uuid: 1, passengers: [child, child])
        XCTAssertThrowsError(try EntityPatch(before: [], after: [repeatedChild], scoped: true).applying(to: []))
        let neighbor = node("horse", x: 18.5, passengers: [node("chicken", x: 18.75)])
        XCTAssertEqual(try EntityPatch(before: [], after: [added], scoped: true).applying(to: [neighbor]), [neighbor, added])
    }

    func testChangedAnonymousTypesAndChangedNamedDataAreNotAcceptedAsFresh() throws {
        for identified in [false, true] {
            let root = node("cow", x: 1.5, uuid: identified ? 1 : nil)
            guard case .compound(var fields) = root else { return XCTFail("Expected compound") }
            fields["Empty"] = .list(type: 2, [])
            let changed = NBT.compound(fields)
            XCTAssertThrowsError(try EntityPatch(before: [root], after: [], scoped: true).applying(to: [changed]))
            XCTAssertThrowsError(try EntityPatch(before: [root], after: [], scoped: false, selected: true).applying(to: [changed]))
        }
    }

    func testAnonymousKeysKeepExactUTF8AndTypedValues() throws {
        let root = node("cow", x: 1.5)
        guard case .compound(var first) = root else { return XCTFail("Expected compound") }
        first["Name"] = .string("\u{e9}")
        var second = first
        second["Name"] = .string("e\u{301}")
        let a = NBT.compound(first)
        let b = NBT.compound(second)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(try EntityPatch(before: [a], after: [], scoped: true).applying(to: [a, b]), [b])
        XCTAssertEqual(try EntityPatch(before: [a], after: [a], scoped: true).applying(to: [a, b]), [a, b])
    }

    private func node(_ id: String, x: Double, uuid: Int32? = nil, passengers: [NBT] = []) -> NBT {
        var fields = NBTCompound([
            "id": .string("minecraft:" + id), "Pos": .list(type: 6, [.double(x), .double(1), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        if let uuid { fields["UUID"] = .ints([0, 0, 0, uuid]) }
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
        return .compound(fields)
    }
}
