import Concurrency
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class DeepNBTSaveTests: XCTestCase {
    func testDeepForeignNBTInTerrainAndEntitiesSurvivesEditSaveAndUndo() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let deep = nested()
        var terrain = try SaveWorldFixture.fields(fixture.root())
        terrain["test:deep"] = deep
        var entities = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        entities["test:deep"] = deep
        entities["DataVersion"] = .int(2860)
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(terrain))], to: fixture.world.appendingPathComponent("region"))
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(entities))], to: fixture.world.appendingPathComponent("entities"))
        let expected = try NBTWriter.encode(deep)
        let document = fixture.document()
        try await fixture.edit(document)
        _ = try await document.save()
        XCTAssertEqual(try NBTWriter.encode(XCTUnwrap(fixture.root()["test:deep"])), expected)
        XCTAssertEqual(try NBTWriter.encode(XCTUnwrap(fixture.root(folder: "entities")["test:deep"])), expected)
        XCTAssertEqual(try fixture.root(folder: "entities")["DataVersion"], .int(2860))
        _ = try await document.travel(to: 0, id: UUID())
        _ = try await document.save()
        XCTAssertEqual(try NBTWriter.encode(XCTUnwrap(fixture.root()["test:deep"])), expected)
        XCTAssertEqual(try NBTWriter.encode(fixture.root(folder: "entities")), try NBTWriter.encode(.compound(entities)))
        XCTAssertEqual(
            try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))),
            try NBTWriter.encode(fixture.relitNeighbor()))
    }

    func testDeepPlayerNBTCanBeEditedAndSavedWithoutChangingForeignTypesOrNeighbors() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try Deflater.encode(NBTWriter.encode(.compound(["Data": .compound(["DataVersion": .int(3955)])])), gzip: true).write(
            to: fixture.world.appendingPathComponent("level.dat"))
        let root: NBT = .compound([
            "DataVersion": .int(3955), "UUID": .ints([1, 2, 3, 4]), "Name": .string("Deep"),
            "Pos": .list(type: 6, [.double(1), .double(2), .double(3)]), "test:deep": nested(),
        ])
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: fixture.profile)
        let worker = WorkPool(name: "Deep player NBT", count: 1)
        let world = fixture.world
        let catalog = try await worker.run { try PlayerStorage.catalog(world) }
        let player = try XCTUnwrap(catalog.items.first { $0.file.resolvingSymlinksInPath() == fixture.profile.resolvingSymlinksInPath() })
        let original = try NBTWriter.encode(XCTUnwrap(player.player["test:deep"]))
        let parsed = try await worker.run { try SNBT.decode(SNBT.encode(player.player)).preservingEmptyListTypes(from: player.player) }
        var fields = try SaveWorldFixture.fields(parsed)
        fields["Pos"] = .list(type: 6, [.double(5), .double(6), .double(7)])
        let updated = NBT.compound(fields)
        let saved = try await worker.run { try PlayerStorage.save(player, updated) }
        XCTAssertEqual(try NBTWriter.encode(XCTUnwrap(saved.player["test:deep"])), original)
        XCTAssertEqual(saved.position, SIMD3(5, 6, 7))
        let reloaded = try XCTUnwrap(
            PlayerStorage.catalog(fixture.world).items.first { $0.file.resolvingSymlinksInPath() == fixture.profile.resolvingSymlinksInPath() })
        XCTAssertEqual(try NBTWriter.encode(reloaded.player), try NBTWriter.encode(.compound(fields)))
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(AnvilReader(world: fixture.world).source(SaveWorldFixture.neighbor))), fixture.neighborPayload)
    }

    func testMaximumDepthBinaryAndTextRoundTripOnTheBoundedWorker() async throws {
        var value: NBT = .byte(7)
        for _ in 0..<511 { value = .compound(["v": value]) }
        let root = value
        let worker = WorkPool(name: "Maximum depth NBT", count: 1)
        let bytes = try await worker.run {
            let expected = try NBTWriter.encode(root)
            var reader = NBTReader(expected)
            let parsed = try reader.read()
            let text = try SNBT.encode(parsed)
            let edited = try SNBT.decode(text).preservingEmptyListTypes(from: parsed)
            return (expected, try NBTWriter.encode(edited))
        }
        XCTAssertEqual(bytes.0, bytes.1)
    }

    private func nested() -> NBT {
        var value = SaveWorldFixture.typed
        for _ in 0..<300 { value = .compound(["nested": value]) }
        return value
    }
}
