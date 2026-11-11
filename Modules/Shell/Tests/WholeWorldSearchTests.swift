import Document
import Formats
import Inspection
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class WholeWorldSearchTests: XCTestCase {
    func testUUIDSearchUsesTheSameIdentityForNearbyAndWholeWorldIncludingPassengers() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let file = fixture.world.appendingPathComponent("entities/r.0.0.mca")
        let original = try Data(contentsOf: file)
        let document = fixture.document()
        let search = ObjectSearchSession(document: document)
        search.kind = .creatures
        for scope in ObjectSearchScope.allCases {
            search.scope = scope
            for (uuid, id) in [
                ("00000001-0000-0002-0000-000300000004", "minecraft:pig"),
                ("00000005-0000-0006-0000-000700000008", "minecraft:chicken"),
            ] {
                search.text = uuid
                search.find(selection: nil, cells: nil, center: .zero)
                await search.waitUntilIdle()
                XCTAssertEqual(search.result?.total, 1, search.status)
                XCTAssertEqual(search.chosen?.identity, id)
                let valid = await search.validate()
                XCTAssertTrue(valid)
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testEmptyRegionFilesDoNotHideTerrainOrAddUnreadableSearchResults() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let entities = fixture.world.appendingPathComponent("entities/r.0.0.mca")
        let empty = fixture.world.appendingPathComponent("region/r.-1.-5.mca")
        try Data().write(to: entities)
        try Data().write(to: empty)
        let search = ObjectSearchSession(document: fixture.document())
        search.scope = .wholeWorld
        search.kind = .blocks
        search.text = "stone"
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.searchedColumns, 3)
        XCTAssertEqual(search.result?.total, 3 * 4095)
        XCTAssertEqual(search.result?.unavailableColumns, 0)
        XCTAssertFalse(search.status.contains("unreadable"), search.status)
        XCTAssertEqual(try Data(contentsOf: entities), Data())
        XCTAssertEqual(try Data(contentsOf: empty), Data())
    }

    func testWholeWorldFindsDistantUnsavedEditsAndNeverScansAnotherDimension() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let search = ObjectSearchSession(document: document)
        _ = try await document.fill(BlockSelection(SaveWorldFixture.distant, SaveWorldFixture.distant), with: SaveWorldFixture.glass, id: UUID())
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: fixture.world.appendingPathComponent("level.dat"))
        let created = BlockPosition(x: 1024, y: 1, z: 1)
        let area = BlockSelection(created, created)
        _ = try await document.createColumns(area, id: UUID())
        _ = try await document.fill(area, with: SaveWorldFixture.glass, id: UUID())
        let nether = fixture.world.appendingPathComponent("DIM-1/region")
        try FileManager.default.createDirectory(at: nether, withIntermediateDirectories: true)
        try Data([1]).write(to: nether.appendingPathComponent("r.0.0.mca"))
        search.text = "glass"
        search.kind = .blocks
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 0)
        search.scope = .wholeWorld
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.matches.map(\.block), [SaveWorldFixture.distant, created])
        XCTAssertEqual(search.result?.searchedColumns, 4)
        XCTAssertTrue(search.status.contains("in the current dimension"), search.status)
        XCTAssertFalse(search.status.contains("unreadable"), search.status)
        let unchanged = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(SaveWorldFixture.second))
        XCTAssertEqual(unchanged.column.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertNil(try DocumentPersistence.world(fixture.world).source(created.column))
        let valid = await search.validate()
        XCTAssertTrue(valid)
        _ = try await document.undo(id: UUID())
        let stale = await search.validate()
        XCTAssertFalse(stale)
    }

    func testSelectionKeepsItsExactShapeAndInventoryPathsInWholeWorldMode() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let search = ObjectSearchSession(document: fixture.document())
        let point = BlockPosition(x: 514, y: 1, z: 2)
        let selection = BlockSelection(point, point)
        search.scope = .wholeWorld
        search.inSelection = true
        search.kind = .inventory
        search.text = "stone"
        search.find(selection: selection, cells: [], center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 0)
        search.find(selection: selection, cells: [point], center: .zero)
        await search.waitUntilIdle()
        let found = try XCTUnwrap(search.chosen, search.status)
        XCTAssertEqual(found.block, point)
        XCTAssertEqual(found.item?.path, [.key("Items"), .index(0)])
        XCTAssertEqual(found.item?.countKey, "Count")
        XCTAssertEqual(found.item?.count, 3)
        XCTAssertEqual(search.result?.searchedColumns, 1)
        XCTAssertTrue(search.status.contains("in the selection"), search.status)
    }

    func testWholeWorldRetainsOnlyTheNearestResultsAndCountsTheRest() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let search = ObjectSearchSession(document: fixture.document())
        search.scope = .wholeWorld
        search.kind = .blocks
        search.text = "stone"
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        XCTAssertEqual(search.result?.total, 3 * 4095)
        XCTAssertEqual(search.result?.matches.count, ObjectSearch.limit)
        XCTAssertEqual(search.result?.matches.first?.block, .zero)
        XCTAssertEqual(Set(search.result?.matches.map(\.id) ?? []).count, ObjectSearch.limit)
        XCTAssertTrue(search.status.contains("showing the nearest"), search.status)
    }
}
