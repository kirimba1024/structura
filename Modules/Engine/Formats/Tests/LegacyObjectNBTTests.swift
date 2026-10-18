import Formats
import WorldModel
import XCTest

final class LegacyObjectNBTTests: XCTestCase {
    func testBundledAliasesAreUsedBeforeTheUnknownVanillaFallback() throws {
        XCTAssertEqual(try LegacyObjectNBT.identifier("PigZombie"),"minecraft:zombified_piglin")
        XCTAssertEqual(try LegacyObjectNBT.identifier("minecraft:pig_zombie"),"minecraft:zombified_piglin")
        XCTAssertEqual(try LegacyObjectNBT.identifier("UnknownCreature"),"minecraft:unknown_creature")
        XCTAssertEqual(try LegacyObjectNBT.identifier("example:PigZombie"),"example:PigZombie")
    }

    func testLegacyEntityConversionKeepsForeignFieldsAndConvertsPassengers() throws {
        let passenger: NBT = .compound(["id":.string("PigZombie"),"Pos":.list(type: 6,[.double(1),.double(2),.double(3)])])
        let source: NBT = .compound([
            "id":.string("EntityHorse"),"Pos":.list(type: 6,[.double(1),.double(2),.double(3)]),
            "ForeignField":.long(42),"Passengers":.list(type: 10,[passenger])
        ])
        let result = try LegacyObjectNBT.entity(source)
        XCTAssertEqual(result["id"],.string("minecraft:horse"))
        XCTAssertEqual(result["ForeignField"],source["ForeignField"])
        XCTAssertEqual(result["Passengers"]?.items.first?["id"],.string("minecraft:zombified_piglin"))
        XCTAssertEqual(result["Passengers"]?.items.first?["Pos"],passenger["Pos"])
    }
}
