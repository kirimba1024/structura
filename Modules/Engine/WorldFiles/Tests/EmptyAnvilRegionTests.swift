import Document
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class EmptyAnvilRegionTests: XCTestCase {
    func testZeroLengthRegionsReadAndEnumerateAsEmptyAtNegativeCoordinates() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: -17, z: -143)
        let reader = AnvilReader(world: world)
        for folder in ["region", "entities", "poi"] {
            let directory = world.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("r.-1.-5.mca")
            try Data().write(to: file)
            XCTAssertNil(try reader.source(address, folder: folder))
            XCTAssertEqual(try Data(contentsOf: file), Data())
        }
        XCTAssertNil(try DocumentPersistence.world(world).source(address))
        let regions = try reader.regionFiles()
        XCTAssertEqual(regions.count, 2)
        XCTAssertTrue(try XCTUnwrap(regions.first { $0.address == ColumnAddress(x: -1, z: -5) }).columns().isEmpty)
    }

    func testNonemptyTruncatedRegionsStillRefuseReadingAndWritingWithoutChangingBytes() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let folder = world.appendingPathComponent("region")
        let file = folder.appendingPathComponent("r.0.0.mca")
        let address = ColumnAddress(x: 0, z: 0)
        let reader = AnvilReader(world: world)
        for size in [1, 4096, 8191] {
            let bytes = Data(repeating: 7, count: size)
            try bytes.write(to: file)
            XCTAssertThrowsError(try reader.source(address))
            XCTAssertThrowsError(try XCTUnwrap(reader.regionFiles().first).columns())
            XCTAssertThrowsError(try AnvilWriter.prepare([address: Data()], to: folder))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }

    func testWriterInitializesAnEmptyFileAndStillRejectsExternalChanges() throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let folder = world.appendingPathComponent("region")
        let file = folder.appendingPathComponent("r.0.0.mca")
        let address = ColumnAddress(x: 0, z: 0)
        let reader = AnvilReader(world: world)
        let payload = try AnvilReader.payload(XCTUnwrap(reader.source(address)))
        try Data().write(to: file)
        let writes = try AnvilWriter.prepare([address: payload], to: folder)
        XCTAssertEqual(try Data(contentsOf: file), Data())
        for write in writes { try write.install() }
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(address))), payload)
        try Data().write(to: file)
        let pending = try AnvilWriter.prepare([address: payload], to: folder)
        let foreign = Data([1, 2, 3])
        try foreign.write(to: file)
        XCTAssertThrowsError(try XCTUnwrap(pending.first).install()) {
            XCTAssertTrue($0.localizedDescription.contains("changed outside Structura"))
        }
        XCTAssertEqual(try Data(contentsOf: file), foreign)
    }

    func testEmptyEntityAndPOIRegionsAllowTerrainAndEntityEditsUndoSaveAndReopen() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let entities = fixture.world.appendingPathComponent("entities/r.0.0.mca")
        let poi = fixture.world.appendingPathComponent("poi/r.0.0.mca")
        try Data().write(to: entities)
        try Data().write(to: poi)
        let backing = DocumentPersistence.world(fixture.world)
        let source = try XCTUnwrap(backing.source(SaveWorldFixture.first))
        XCTAssertTrue(source.column.entities.isEmpty)
        XCTAssertEqual(source.column.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        let document = fixture.document()
        _ = try await document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        _ = try await document.undo(id: UUID())
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try backing.source(SaveWorldFixture.first)?.column.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
        XCTAssertEqual(try Data(contentsOf: entities), Data())
        XCTAssertEqual(try Data(contentsOf: poi), Data())
        let terrain = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        let selection = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        let edit = RegionEdit(selection: selection, patchingEntities: EntityPatch(before: [], after: [fixture.parent], scoped: false, selected: false))
        _ = try await document.edit([edit], label: "Add entity", id: UUID())
        for step in 0..<3 {
            if step == 1 { _ = try await document.undo(id: UUID()) }
            if step == 2 { _ = try await document.redo(id: UUID()) }
            _ = try await document.save()
            XCTAssertEqual(try fixture.root(folder: "entities")["Entities"], .list(type: 10, step == 1 ? [] : [fixture.parent]))
            XCTAssertEqual(try fixture.root(folder: "entities")["DataVersion"], .int(3955))
            XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), terrain)
        }
        XCTAssertEqual(try fixture.root()["test:foreign"], SaveWorldFixture.typed)
        XCTAssertEqual(
            try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))),
            try NBTWriter.encode(fixture.relitNeighbor()))
        XCTAssertEqual(try Data(contentsOf: fixture.profile), fixture.profileBytes)
        try independentlyCheck(fixture)
    }

    private func independentlyCheck(_ fixture: SaveWorldFixture) throws {
        let expected = fixture.world.appendingPathComponent("expected.nbt")
        try NBTWriter.encode(.compound(["Entities": .list(type: 10, [fixture.parent]), "foreign": SaveWorldFixture.typed])).write(to: expected)
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { repository.deleteLastPathComponent() }
        let script = """
            import sys
            from pathlib import Path
            sys.path.insert(0, sys.argv[1])
            import world_contracts as w
            expected = w.decode(Path(sys.argv[3]).read_bytes())
            world = Path(sys.argv[2])
            entities, _ = w.chunk(world, 'entities', (0, 0))
            terrain, _ = w.chunk(world, 'region', (0, 0))
            assert entities['Entities'] == expected['Entities']
            assert terrain['test:foreign'] == expected['foreign']
            assert (world / 'poi/r.0.0.mca').read_bytes() == b''
            print('Empty region: independent typed NBT verification passed')
            """
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", script, repository.appendingPathComponent("tools").path, fixture.world.path, expected.path]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: output, as: UTF8.self))
    }
}
