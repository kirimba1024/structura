import Meshing
import MapsCore
import WorldModel
import Formats
import Document
@testable import WorldModel
import XCTest
@testable import Shell

final class EntityCreationTests: XCTestCase {
    func testItemsUseDocumentVersionAndKeepCustomStackData() throws {
        let creation = EntityCreation(kind: .item,identifier: "mod:gem",count: 32,nbt: #"{CustomRoot:42L,Item:{components:{"mod:data":{value:7}},id:"wrong",Count:1b,Slot:4b}}"#)
        for version in [3700,3955] {
            let node = try creation.build(at: SIMD3(-2.5,64,3.5),dataVersion: version)
            XCTAssertEqual(node["id"],.string("minecraft:item"))
            XCTAssertEqual(node["CustomRoot"],.long(42))
            XCTAssertEqual(node["Item"]?["id"],.string("mod:gem"))
            XCTAssertEqual(node["Item"]?[version >= 3837 ? "count" : "Count"],version >= 3837 ? .int(32) : .byte(32))
            XCTAssertNil(node["Item"]?[version >= 3837 ? "Count" : "count"])
            XCTAssertNil(node["Item"]?["Slot"])
            XCTAssertEqual(node["Item"]?["components"]?["mod:data"]?["value"],.int(7))
            XCTAssertEqual(try EntityTree.position(node),SIMD3(-2.5,64,3.5))
            XCTAssertNotNil(EntityIdentity(node))
        }
    }

    func testCustomEntityAndPassengersGetFreshIdentities() throws {
        let template = #"{UUID:[I;1,2,3,4],Custom:7L,Passengers:[{id:"minecraft:pig",UUID:[I;5,6,7,8],Pos:[0d,0d,0d]}]}"#
        let creation = EntityCreation(kind: .entity,identifier: "mod:creature",nbt: template)
        let first = try creation.build(at: SIMD3(0.5,1,0.5),dataVersion: 3955)
        let second = try creation.build(at: SIMD3(0.5,1,0.5),dataVersion: 3955)
        XCTAssertEqual(first["id"],.string("mod:creature"))
        XCTAssertEqual(first["Custom"],.long(7))
        XCTAssertNotEqual(first["UUID"],second["UUID"])
        XCTAssertNotEqual(first["Passengers"]?.items.first?["UUID"],second["Passengers"]?.items.first?["UUID"])
        XCTAssertNotNil(EntityIdentity.indexed([first,second]))
    }

    func testPlayersInvalidPositionsAndInvalidItemCountsAreRejected() {
        XCTAssertThrowsError(try EntityCreation(identifier: "minecraft:player").build(at: .zero,dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation().build(at: SIMD3(Double.infinity,0,0),dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation(kind: .item,identifier: "minecraft:stone",count: 0).build(at: .zero,dataVersion: 3955))
        XCTAssertThrowsError(try EntityCreation(nbt: "[]").build(at: .zero,dataVersion: 3955))
    }
}
