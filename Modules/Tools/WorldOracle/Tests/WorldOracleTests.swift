import Formats
import Foundation
import TestSupport
import WorldFiles
import WorldModel
import WorldOracle
import XCTest

final class WorldOracleTests: XCTestCase {
    func testBoundedBlockSequenceAcceptsTheFluidCorpusAndRejectsAnOversizedRequest() throws {
        let edit = try JSONDecoder().decode(
            OracleBlockEdit.self, from: Data(#"{"lower":[0,1,0],"upper":[0,1,0],"block":"minecraft:water[level=15]","paint":false}"#.utf8))
        func scenario(_ count: Int) -> OracleScenario {
            OracleScenario(columns: [[0, 0]], block: [0, 1, 0], parentTag: "unused", offset: [0, 0, 0], edits: Array(repeating: edit, count: count))
        }
        for count in [1, 64, 107, 128] { XCTAssertNoThrow(try scenario(count).validate()) }
        for count in [0, 129] { XCTAssertThrowsError(try scenario(count).validate()) }
    }

    func testAnUnknownPublicationCheckpointRefusesTheSaveBeforeInstallingFiles() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try Data().write(to: fixture.world.appendingPathComponent(".structura-oracle-copy"))
        let report = fixture.world.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: report) }
        let paths = ["region/r.0.0.mca", "poi/r.0.0.mca", "entities/r.0.0.mca"]
        let before = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
        let scenario = OracleScenario(columns: [[0, 0]], block: [1, 1, 1], parentTag: "unused", offset: [0, 0, 0])
        let stop = try OracleSaveStop("before:absent", report: report)
        do {
            _ = try await WorldOracle.edit(fixture.world, scenario, movingEntity: false, saveStop: stop)
            XCTFail("An unknown checkpoint was accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("checkpoint is absent"), error.localizedDescription) }
        XCTAssertEqual(try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }, before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: report.path))
        for request in ["during:file", "before:", "after"] { XCTAssertThrowsError(try OracleSaveStop(request, report: report)) }
    }

    func testReciprocalTransfersKeepBothParentsPassengersAndContainerMetadata() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try Data().write(to: fixture.world.appendingPathComponent(".structura-oracle-copy"))
        var first = try SaveWorldFixture.fields(fixture.parent)
        first["Tags"] = .list(type: 8, [.string("first")])
        var second = try SaveWorldFixture.fields(EntityTree.translated([.compound(first)], by: SIMD3(512.0, 0, 0))[0])
        second["Tags"] = .list(type: 8, [.string("second")])
        second["UUID"] = .ints([11, 12, 13, 14])
        var child = try SaveWorldFixture.fields(XCTUnwrap(second["Passengers"]?.items.first))
        child["UUID"] = .ints([15, 16, 17, 18])
        second["Passengers"] = .list(type: 10, [.compound(child)])
        for (address, node) in [(SaveWorldFixture.first, NBT.compound(first)), (SaveWorldFixture.second, .compound(second))] {
            let root: NBT = .compound([
                "DataVersion": .int(3955), "Position": .ints([Int32(address.x), Int32(address.z)]),
                "Entities": .list(type: 10, [node]), "test:container": SaveWorldFixture.typed,
            ])
            try AnvilWriter.write([address: NBTWriter.encode(root)], to: fixture.world.appendingPathComponent("entities"))
        }
        let scenario = OracleScenario(columns: [[0, 0], [32, 0]], block: [1, 1, 1], parentTag: "first", offset: [512, 0, 0], reciprocalTag: "second")
        let before = try WorldOracle.snapshot(fixture.world, scenario)
        let after = try await WorldOracle.edit(fixture.world, scenario)
        XCTAssertEqual(after.entities.filter { $0.column == [0, 0] }.map(\.uuid), before.entities.filter { $0.column == [32, 0] }.map(\.uuid))
        XCTAssertEqual(after.entities.filter { $0.column == [32, 0] }.map(\.uuid), before.entities.filter { $0.column == [0, 0] }.map(\.uuid))
        for address in [SaveWorldFixture.first, SaveWorldFixture.second] {
            XCTAssertEqual(try fixture.root(address, folder: "entities")["test:container"], SaveWorldFixture.typed)
        }
    }

    func testEditAndReadOnlyVerifyKeepBothUUIDsAndRejectAChangedBlock() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            var parent = try SaveWorldFixture.fields(fixture.parent)
            parent["Tags"] = .list(type: 8, [.string("structura-parent")])
            var root = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
            root["Entities"] = .list(type: 10, [.compound(parent)])
            try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(root))], to: fixture.world.appendingPathComponent("entities"))
            let scenario = OracleScenario(columns: [[0, 0], [32, 0]], block: [1, 1, 1], parentTag: "structura-parent", offset: [512, 0, 0])
            let marker = fixture.world.appendingPathComponent(".structura-oracle-copy")
            defer { try? FileManager.default.removeItem(at: marker) }
            try Data().write(to: marker)
            let before = try WorldOracle.snapshot(fixture.world, scenario)
            let expected = try await WorldOracle.edit(fixture.world, scenario)
            XCTAssertEqual(Set(before.entities.map(\.uuid)), Set(expected.entities.map(\.uuid)))
            XCTAssertEqual(expected.entities.map(\.column), [[32, 0], [32, 0]])
            XCTAssertEqual(expected.blockEntities, before.blockEntities)
            XCTAssertEqual(expected.entities.filter { $0.parent != nil }.count, 1)
            XCTAssertEqual(try WorldOracle.verify(fixture.world, scenario, expected).entities, expected.entities)
            try AnvilWriter.write(
                [SaveWorldFixture.first: NBTWriter.encode(fixture.original[SaveWorldFixture.first]!)], to: fixture.world.appendingPathComponent("region"))
            XCTAssertThrowsError(try WorldOracle.verify(fixture.world, scenario, expected))
        }
    }

    func testUnmarkedSourceCannotBeEditedAndInvalidScenarioFailsBeforeIO() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let scenario = OracleScenario(columns: [[0, 0], [32, 0]], block: [1, 1, 1], parentTag: "structura-parent", offset: [512, 0, 0])
        let before = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        for movingEntity in [false, true] {
            do {
                _ = try await WorldOracle.edit(fixture.world, scenario, movingEntity: movingEntity)
                XCTFail("An original world must be refused")
            } catch { XCTAssertTrue(error.localizedDescription.contains("managed temporary")) }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), before)
        XCTAssertThrowsError(try WorldOracle.snapshot(fixture.world, .init(columns: [[0]], block: [], parentTag: "", offset: [])))
    }

    func testBlockOnlyEditNeedsNoEntityTagAndKeepsEntitiesProfilesAndNeighborData() async throws {
        for version in [3465, 3955] {
            let fixture = try SaveWorldFixture(version: version)
            defer { fixture.remove() }
            try Data().write(to: fixture.world.appendingPathComponent(".structura-oracle-copy"))
            let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(Int32(version)), "test:metadata": SaveWorldFixture.typed])])
            try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: fixture.world.appendingPathComponent("level.dat"))
            let scenario = OracleScenario(columns: [[0, 0], [1, 0], [32, 0]], block: [1, 1, 1], parentTag: "absent", offset: [512, 0, 0])
            let before = try WorldOracle.snapshot(fixture.world, scenario)
            let paths = ["level.dat", "entities/r.0.0.mca", "region/r.1.0.mca"]
            let files = try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }
            let actual = try await WorldOracle.edit(fixture.world, scenario, movingEntity: false)
            XCTAssertEqual(actual.block, "minecraft:glass")
            XCTAssertEqual(actual.entities, before.entities)
            XCTAssertEqual(actual.blockEntities, before.blockEntities)
            XCTAssertEqual(try WorldOracle.verify(fixture.world, scenario, actual).entities, before.entities)
            XCTAssertEqual(try paths.map { try Data(contentsOf: fixture.world.appendingPathComponent($0)) }, files)
            XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
            let neighbor = try fixture.root(SaveWorldFixture.neighbor)
            XCTAssertEqual(neighbor["isLightOn"], .byte(0))
            XCTAssertEqual(neighbor["block_entities"], fixture.original[SaveWorldFixture.neighbor]?["block_entities"])
            XCTAssertEqual(neighbor["test:foreign"], SaveWorldFixture.typed)
            XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
        }
    }
}
