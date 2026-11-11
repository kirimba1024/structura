import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class ColumnCreationSafetyTests: XCTestCase {
    private func fixture() throws -> SaveWorldFixture {
        let fixture = try SaveWorldFixture()
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Creation safety")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: fixture.world.appendingPathComponent("level.dat"))
        return fixture
    }

    func testTerrainCreationRefusesPreexistingSidecarContainersWithoutChangingHistoryOrFiles() async throws {
        for folders in [["entities"], ["poi"], ["entities", "poi"]] {
            let fixture = try fixture()
            defer { fixture.remove() }
            let address = SaveWorldFixture.first
            let reader = AnvilReader(world: fixture.world)
            for folder in ["region", "entities", "poi"] where !folders.contains(folder) {
                try AnvilWriter.write([:], to: fixture.world.appendingPathComponent(folder), removing: [address])
            }
            let originals = try Dictionary(
                uniqueKeysWithValues: folders.map { folder in
                    (folder, try XCTUnwrap(reader.source(address, folder: folder)).payload)
                })
            XCTAssertNoThrow(try DocumentPersistence.world(fixture.world).growthInfo())
            let document = fixture.document()
            do {
                _ = try await document.createColumns(BlockSelection(.zero, .zero), id: UUID())
                XCTFail("Terrain creation accepted preexisting sidecars")
            } catch { XCTAssertTrue(error.localizedDescription.contains("without terrain"), error.localizedDescription) }
            let status = await document.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            XCTAssertNil(try reader.source(address))
            for folder in folders { XCTAssertEqual(try reader.source(address, folder: folder)?.payload, originals[folder]) }
        }
    }

    func testAnActuallyEmptyColumnStillSupportsSaveUndoRedoAndSave() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let address = SaveWorldFixture.first
        for folder in ["region", "entities", "poi"] { try AnvilWriter.write([:], to: fixture.world.appendingPathComponent(folder), removing: [address]) }
        let document = fixture.document()
        let reader = AnvilReader(world: fixture.world)
        _ = try await document.createColumns(BlockSelection(.zero, .zero), id: UUID())
        _ = try await document.save()
        XCTAssertNotNil(try reader.read(address))
        _ = try await document.undo(id: UUID())
        _ = try await document.save()
        XCTAssertNil(try reader.source(address))
        _ = try await document.redo(id: UUID())
        _ = try await document.save()
        XCTAssertNotNil(try reader.read(address))
    }

    func testSidecarsAppearingAfterCreateRejectSaveBeforeTerrainPublication() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let address = SaveWorldFixture.first
        let reader = AnvilReader(world: fixture.world)
        let entities = try AnvilReader.payload(XCTUnwrap(reader.source(address, folder: "entities")))
        for folder in ["region", "entities", "poi"] { try AnvilWriter.write([:], to: fixture.world.appendingPathComponent(folder), removing: [address]) }
        let document = fixture.document()
        _ = try await document.createColumns(BlockSelection(.zero, .zero), id: UUID())
        try AnvilWriter.write([address: entities], to: fixture.world.appendingPathComponent("entities"))
        do {
            _ = try await document.save()
            XCTFail("Saved terrain over a new foreign container")
        } catch { XCTAssertTrue(error.localizedDescription.contains("without terrain"), error.localizedDescription) }
        XCTAssertNil(try reader.source(address))
        XCTAssertEqual(try AnvilReader.payload(XCTUnwrap(reader.source(address, folder: "entities"))), entities)
        let status = await document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
    }
}
