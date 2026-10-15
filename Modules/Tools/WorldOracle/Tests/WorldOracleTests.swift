import WorldOracle
import Formats
import TestSupport
import WorldFiles
import WorldModel
import Foundation
import XCTest

final class WorldOracleTests: XCTestCase {
    func testEditAndReadOnlyVerifyKeepBothUUIDsAndRejectAChangedBlock() async throws {
        for version in [3465,3955] {
            let fixture = try SaveWorldFixture(version: version); defer { fixture.remove() }
            var parent = try SaveWorldFixture.fields(fixture.parent)
            parent["Tags"] = .list(type: 8,[.string("structura-parent")])
            var root = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
            root["Entities"] = .list(type: 10,[.compound(parent)])
            try AnvilWriter.write([SaveWorldFixture.first:NBTWriter.encode(.compound(root))],to: fixture.world.appendingPathComponent("entities"))
            let scenario = OracleScenario(columns: [[0,0],[32,0]],block: [1,1,1],parentTag: "structura-parent",offset: [512,0,0])
            let marker = fixture.world.appendingPathComponent(".structura-oracle-copy")
            defer { try? FileManager.default.removeItem(at: marker) }
            try Data().write(to: marker)
            let before = try WorldOracle.snapshot(fixture.world,scenario)
            let expected = try await WorldOracle.edit(fixture.world,scenario)
            XCTAssertEqual(Set(before.entities.map(\.uuid)),Set(expected.entities.map(\.uuid)))
            XCTAssertEqual(expected.entities.map(\.column),[[32,0],[32,0]])
            XCTAssertEqual(expected.blockEntities,before.blockEntities)
            XCTAssertEqual(expected.entities.filter { $0.parent != nil }.count,1)
            XCTAssertEqual(try WorldOracle.verify(fixture.world,scenario,expected).entities,expected.entities)
            try AnvilWriter.write([SaveWorldFixture.first:NBTWriter.encode(fixture.original[SaveWorldFixture.first]!)],to: fixture.world.appendingPathComponent("region"))
            XCTAssertThrowsError(try WorldOracle.verify(fixture.world,scenario,expected))
        }
    }

    func testUnmarkedSourceCannotBeEditedAndInvalidScenarioFailsBeforeIO() async throws {
        let fixture = try SaveWorldFixture(); defer { fixture.remove() }
        let scenario = OracleScenario(columns: [[0,0],[32,0]],block: [1,1,1],parentTag: "structura-parent",offset: [512,0,0])
        let before = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        for movingEntity in [false,true] {
            do { _ = try await WorldOracle.edit(fixture.world,scenario,movingEntity: movingEntity); XCTFail("An original world must be refused") }
            catch { XCTAssertTrue(error.localizedDescription.contains("managed temporary")) }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")),before)
        XCTAssertThrowsError(try WorldOracle.snapshot(fixture.world,.init(columns: [[0]],block: [],parentTag: "",offset: [])))
    }

    func testBlockOnlyEditNeedsNoEntityTagAndKeepsEntitiesProfilesAndNeighborPayloads() async throws {
        for version in [3465,3955] {
            let fixture = try SaveWorldFixture(version: version); defer { fixture.remove() }
            try Data().write(to: fixture.world.appendingPathComponent(".structura-oracle-copy"))
            let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(Int32(version)),"test:metadata":SaveWorldFixture.typed])])
            try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: fixture.world.appendingPathComponent("level.dat"))
            let scenario = OracleScenario(columns: [[0,0],[1,0],[32,0]],block: [1,1,1],parentTag: "absent",offset: [512,0,0])
            let before = try WorldOracle.snapshot(fixture.world,scenario)
            let paths = ["level.dat","entities/r.0.0.mca","region/r.1.0.mca"]
            let files = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
            let actual = try await WorldOracle.edit(fixture.world,scenario,movingEntity: false)
            XCTAssertEqual(actual.block,"minecraft:glass")
            XCTAssertEqual(actual.entities,before.entities)
            XCTAssertEqual(actual.blockEntities,before.blockEntities)
            XCTAssertEqual(try WorldOracle.verify(fixture.world,scenario,actual).entities,before.entities)
            XCTAssertEqual(try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) },files)
            XCTAssertEqual(try Data(contentsOf: fixture.profile),fixture.profileBytes)
            let neighbor = try XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))
            XCTAssertEqual(try AnvilReader.payload(neighbor),fixture.neighborPayload)
            XCTAssertEqual(try fixture.root()["test:foreign"],SaveWorldFixture.typed)
        }
    }
}
