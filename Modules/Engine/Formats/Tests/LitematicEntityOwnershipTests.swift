import Formats
import WorldModel
import XCTest

final class LitematicEntityOwnershipTests: XCTestCase {
    func testMovedExistingRootsKeepTheirRegionAndNewExternalRootsAreSavedOnce() throws {
        let left = entity(1, x: 0.5)
        let anonymous = entity(nil, x: -10.25)
        let right = entity(2, x: -10.5)
        let original = try root(left: [left, anonymous], right: [right])
        let value = try LitematicFormat.read(original)
        let moved = try EntityTree.translated([left], by: SIMD3(40, 0, 0), dataVersion: value.dataVersion)[0]
        let outside = entity(3, x: 100.5)
        let insideRight = entity(4, x: 16.5)
        let roots = [moved, anonymous] + Array(try XCTUnwrap(value.entities).dropFirst(2)) + [outside, insideRight]
        let changed = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: value.indices, objects: value.objects, entities: roots)
        let saved = try LitematicFormat.updating(original, with: changed)
        let leftRoots = saved["Regions"]?["Left"]?["Entities"]?.items ?? []
        let rightRoots = saved["Regions"]?["Right"]?["Entities"]?.items ?? []
        XCTAssertEqual(leftRoots.count, 3)
        XCTAssertTrue(leftRoots.contains(moved))
        XCTAssertTrue(leftRoots.contains(anonymous))
        XCTAssertTrue(leftRoots.contains(outside))
        XCTAssertEqual(rightRoots.count, 2)
        XCTAssertTrue(rightRoots.contains(right))
        XCTAssertTrue(rightRoots.contains(entity(4, x: 0.5)))
        let reopened = try LitematicFormat.read(saved)
        XCTAssertEqual(reopened.entities?.count, roots.count)
        XCTAssertEqual(
            (reopened.entities ?? []).reduce(into: [NBT: Int]()) { $0[$1, default: 0] += 1 }, roots.reduce(into: [NBT: Int]()) { $0[$1, default: 0] += 1 })
    }

    func testNewEntityInAddedBlockRegionBelongsToThatExtension() throws {
        let original = try root(left: [entity(1, x: -0.25)], right: [entity(2, x: 0.5)])
        let value = try LitematicFormat.read(original)
        let point = BlockPosition(x: 8, y: 0, z: 0)
        var indices = value.indices
        let stone = try XCTUnwrap(value.palette.firstIndex { $0.name == "minecraft:stone" })
        indices[point.x] = UInt32(stone)
        let added = entity(3, x: 8.5, y: 0.5)
        let changed = BlockClipboard(
            dataVersion: value.dataVersion, size: value.size, palette: value.palette, indices: indices, objects: value.objects,
            entities: (value.entities ?? []) + [added])
        let saved = try LitematicFormat.updating(original, with: changed)
        let regions = try LitematicFormat.regions(saved)
        let extensionRegion = try XCTUnwrap(regions.first { $0.name.hasPrefix("Structura extension") })
        XCTAssertEqual(extensionRegion.minimum, SIMD3(8, 0, 0))
        XCTAssertEqual(extensionRegion.root["Entities"]?.items, [entity(3, x: 0.5, y: 0.5)])
        for name in ["Left", "Right"] { XCTAssertEqual(saved["Regions"]?[name]?["Entities"], original["Regions"]?[name]?["Entities"]) }
        let reopened = try LitematicFormat.read(saved)
        XCTAssertEqual(reopened.state(point)?.name, "minecraft:stone")
        XCTAssertEqual(reopened.entities?.count, 3)
        XCTAssertEqual(try XCTUnwrap(EntityIdentity.indexed(reopened.entities ?? [])), try XCTUnwrap(EntityIdentity.indexed(changed.entities ?? [])))
    }

    func testIdenticalAnonymousRootsFromTwoRegionsAreNotDuplicatedOrDropped() throws {
        let left = entity(nil, x: -10.25)
        let right = entity(nil, x: -26.25)
        let original = try root(left: [left], right: [right])
        let value = try LitematicFormat.read(original)
        XCTAssertEqual(value.entities?.first, value.entities?.last)
        let saved = try LitematicFormat.updating(original, with: value)
        XCTAssertEqual(saved["Regions"]?["Left"]?["Entities"]?.items, [left])
        XCTAssertEqual(saved["Regions"]?["Right"]?["Entities"]?.items, [right])
        XCTAssertEqual(try LitematicFormat.read(saved).entities?.count, 2)
    }

    private func root(left: [NBT], right: [NBT]) throws -> NBT {
        func region(_ position: Int32, _ entities: [NBT]) throws -> NBT {
            let value = BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 2), palette: [BlockState(name: "minecraft:stone", properties: [:])],
                indices: Array(repeating: 0, count: 8), objects: [], entities: entities)
            let root = try LitematicFormat.root(value)
            guard case .compound(var fields)? = root["Regions"]?["Selection"] else { throw WorldError.invalid("Missing fixture region") }
            fields["Position"] = .compound(["x": .int(position), "y": .int(0), "z": .int(0)])
            return .compound(fields)
        }
        return .compound([
            "Version": .int(6), "MinecraftDataVersion": .int(3955), "Regions": .compound(["Left": try region(0, left), "Right": try region(16, right)]),
        ])
    }

    private func entity(_ id: Int32?, x: Double, y: Double = 1) -> NBT {
        var fields: [String: NBT] = [
            "id": .string("minecraft:ocelot"), "Pos": .list(type: 6, [.double(x), .double(y), .double(0.5)]),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ]
        if let id { fields["UUID"] = .ints([0, 0, 0, id]) }
        return .compound(fields)
    }
}
