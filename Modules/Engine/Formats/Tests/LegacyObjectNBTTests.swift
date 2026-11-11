import Formats
import WorldModel
import XCTest

final class LegacyObjectNBTTests: XCTestCase {
    func testLocalFramePositionReconstructsAnAbsoluteLegacyAnchor() throws {
        let position = NBT.list(type: 6, [.double(79.5), .double(19.5), .double(15.03125)])
        let source: NBT = .compound([
            "id": .string("ItemFrame"), "Facing": .byte(0), "Pos": position,
            "TileX": .int(9789), "TileY": .int(78), "TileZ": .int(5029), "Foreign": .short(300),
        ])
        let converted = try LegacyObjectNBT.entity(source)
        XCTAssertEqual(converted["Pos"], position)
        XCTAssertEqual(converted["TileX"], .int(79))
        XCTAssertEqual(converted["TileY"], .int(19))
        XCTAssertEqual(converted["TileZ"], .int(15))
        XCTAssertEqual(converted["Foreign"], source["Foreign"])
    }

    func testUnusableEntityPositionsKeepTheirOriginalTypedRecord() throws {
        let source: NBT = .compound([
            "id": .string("Arrow"), "Pos": .list(type: 6, [.double(.nan), .double(.nan), .double(.nan)]),
            "xTile": .short(-1222), "yTile": .short(8), "zTile": .short(465), "Exact": .long(9_007_199_254_740_993),
        ])
        let converted = try LegacyObjectNBT.entity(source)
        XCTAssertEqual(converted["id"], .string(LegacyBlockContext.unplacedName))
        XCTAssertEqual(converted[LegacyBlockContext.unplacedField], source)
        XCTAssertNoThrow(try WorldEntity.validateRoots([converted]))
        XCTAssertThrowsError(try LegacyBlockContext.validateGameNBT([converted]))
        var reader = NBTReader(try NBTWriter.encode(.compound(["entity": converted])))
        XCTAssertEqual(try reader.read()["entity"]?[LegacyBlockContext.unplacedField], source)
    }
    func testForeignDataAndExtraArePreservedWithoutOverridingTheEntity() throws {
        let position = NBT.list(type: 6, [.double(1), .double(2), .double(3)])
        let foreign = NBT.compound(["id": .string("example:payload"), "Pos": .ints([8, 9, 10]), "exact": .long(9_007_199_254_740_993)])
        let node: NBT = .compound(["id": .string("Pig"), "Pos": position, "Data": foreign, "Extra": foreign])
        let converted = try LegacyObjectNBT.entity(node)
        XCTAssertEqual(converted["id"], .string("minecraft:pig"))
        XCTAssertEqual(converted["Pos"], position)
        XCTAssertEqual(converted["Data"], foreign)
        XCTAssertEqual(converted["Extra"], foreign)
        let wrapper: NBT = .compound(["Data": node])
        let unwrapped = try LegacyObjectNBT.entity(wrapper)
        XCTAssertEqual(unwrapped["Data"], node)
        XCTAssertEqual(unwrapped["Pos"], position)
        let namedWrapper = try LegacyObjectNBT.entity(.compound(["id": .string("Pig"), "Extra": .compound(["Pos": position])]))
        XCTAssertEqual(namedWrapper["Pos"], position)
        XCTAssertEqual(namedWrapper["Extra"], .compound(["Pos": position]))
    }
    func testBundledAliasesAreUsedBeforeTheUnknownVanillaFallback() throws {
        XCTAssertEqual(try LegacyObjectNBT.identifier("PigZombie"), "minecraft:zombified_piglin")
        XCTAssertEqual(try LegacyObjectNBT.identifier("minecraft:pig_zombie"), "minecraft:zombified_piglin")
        XCTAssertEqual(try LegacyObjectNBT.identifier("UnknownCreature"), "minecraft:unknown_creature")
        XCTAssertEqual(try LegacyObjectNBT.identifier("example:PigZombie"), "example:PigZombie")
        XCTAssertEqual(try LegacyObjectNBT.identifier("pixelmon.Trainer"), "pixelmon.Trainer")
    }

    func testHorizontalLegacyHangingDirectionsKeepTheirSavedPositionAndAnchor() throws {
        for kind in ["Painting", "ItemFrame"] {
            for direction in 0..<4 {
                let position = NBT.list(type: 6, [.double(1.25), .double(2.5), .double(3.75)])
                let node: NBT = .compound([
                    "id": .string(kind), "Pos": position, "Facing": .byte(Int8(direction)),
                    "TileX": .int(1), "TileY": .int(2), "TileZ": .int(3), "Motive": .string("Kebab"),
                ])
                let converted = try LegacyObjectNBT.entity(node)
                XCTAssertEqual(converted["Pos"], position)
                XCTAssertEqual(converted["TileX"], node["TileX"])
                XCTAssertEqual(try EntityAttachment.read(converted)?.direction, [.south, .west, .north, .east][direction])
            }
        }
    }

    func testLegacyEntityConversionKeepsForeignFieldsAndConvertsPassengers() throws {
        let passenger: NBT = .compound(["id": .string("PigZombie"), "Pos": .list(type: 6, [.double(1), .double(2), .double(3)])])
        let source: NBT = .compound([
            "id": .string("EntityHorse"), "Pos": .list(type: 6, [.double(1), .double(2), .double(3)]),
            "ForeignField": .long(42), "Passengers": .list(type: 10, [passenger]),
        ])
        let result = try LegacyObjectNBT.entity(source)
        XCTAssertEqual(result["id"], .string("minecraft:horse"))
        XCTAssertEqual(result["ForeignField"], source["ForeignField"])
        XCTAssertEqual(result["Passengers"]?.items.first?["id"], .string("minecraft:zombified_piglin"))
        XCTAssertEqual(result["Passengers"]?.items.first?["Pos"], passenger["Pos"])
    }
}
