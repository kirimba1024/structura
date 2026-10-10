import XCTest
@testable import Structura

@MainActor final class PlayerDraftTests: XCTestCase {
    private func secondPlayer(_ scenario: PlayerSaveScenario) throws -> PlayerData {
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        try scenario.original.write(to: file)
        return try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.file.lastPathComponent == file.lastPathComponent })
    }

    private func session(_ scenario: PlayerSaveScenario) async -> PlayerSession {
        let session = PlayerSession()
        session.world = scenario.world; session.draft = scenario.draft
        await session.reload()
        session.choose(scenario.player.id)
        return session
    }

    func testChoosingReopeningAndRefreshingKeepEachPlayersDraft() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let second = try secondPlayer(scenario),session = await session(scenario)
        let firstText = try SNBT.encode(scenario.updated)
        session.text = firstText
        session.choose(scenario.player.id)
        XCTAssertEqual(session.text,firstText)
        session.choose(second.id)
        let secondText = session.text.replacingOccurrences(of: "42L",with: "43L")
        session.text = secondText
        session.choose(scenario.player.id)
        await session.loadIfNeeded(); await session.reload()
        XCTAssertEqual(session.text,firstText)
        session.choose(second.id)
        XCTAssertEqual(session.text,secondText); XCTAssertTrue(session.hasUnsavedChanges)
        await session.reload(discardingDrafts: true)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(try SNBT.decode(session.text),second.player)
    }

    func testReloadKeepsTheOriginalDigestForAnUnsavedDraftAndRefusesExternalOverwrite() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let session = await session(scenario)
        session.text = session.text.replacingOccurrences(of: "42L",with: "43L")
        let text = session.text
        let external = try Deflater.encode(NBTWriter.encode(scenario.updated),gzip: true)
        try external.write(to: scenario.file)
        await session.reload()
        XCTAssertEqual(session.text,text)
        XCTAssertEqual(session.selected?.digest,scenario.player.digest)
        let saved = await session.save()
        XCTAssertFalse(saved); XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertTrue(session.status.contains("outside Structura"))
        XCTAssertEqual(try Data(contentsOf: scenario.file),external)
    }

    func testSaveAllWritesBothDraftsAndKeepsTheChosenPlayer() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let second = try secondPlayer(scenario),session = await session(scenario)
        session.text = try SNBT.encode(scenario.updated)
        session.choose(second.id)
        session.text = session.text.replacingOccurrences(of: "42L",with: "43L")
        try await session.saveAll()
        XCTAssertEqual(session.chosen,second.id); XCTAssertFalse(session.hasUnsavedChanges)
        let players = try PlayerStorage.list(scenario.world)
        XCTAssertEqual(players.first { $0.id == scenario.player.id }?.player,scenario.updated)
        XCTAssertEqual(players.first { $0.id == second.id }?.player["CustomPlayer"],.long(43))
    }

    func testPlayerTextSavePreservesEmptyListsAtEveryDepth() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        guard case .compound(var fields) = scenario.player.player else { return XCTFail() }
        fields["EmptyCompounds"] = .list(type: 10,[])
        fields["Nested"] = .compound(["EmptyLongs":.list(type: 4,[])])
        fields["Inventory"] = .list(type: 10,[])
        let original = NBT.compound(fields)
        try Deflater.encode(NBTWriter.encode(original),gzip: true).write(to: scenario.file)
        let session = await session(scenario)
        session.text = session.text.replacingOccurrences(of: "42L",with: "43L")
        let saved = await session.save()
        XCTAssertTrue(saved,session.status)
        let restored = try XCTUnwrap(PlayerStorage.list(scenario.world).first).player
        XCTAssertEqual(restored["EmptyCompounds"],original["EmptyCompounds"])
        XCTAssertEqual(restored["Nested"],original["Nested"])
        XCTAssertEqual(restored["Inventory"],original["Inventory"])
        XCTAssertEqual(restored["CustomPlayer"],.long(43))
    }

    func testUnknownVersionCannotCreateAPlayerSaveTransaction() throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let source = scenario.player
        let unknown = PlayerData(id: source.id,name: source.name,file: source.file,world: source.world,nested: source.nested,root: source.root,player: source.player,digest: source.digest,dataVersion: 0)
        XCTAssertThrowsError(try PlayerStorage.save(unknown,scenario.updated,draft: scenario.draft))
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
        XCTAssertTrue(WorldBackups.list(document: scenario.world,isWorld: true,draft: scenario.draft).isEmpty)
    }

    func testPlayerSavesPruneRecentBackupsAndKeepTheOriginalProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let session = await session(scenario)
        for index in 0..<12 {
            session.text = session.text.replacingOccurrences(of: "\(42+index)L",with: "\(43+index)L")
            let saved = await session.save()
            XCTAssertTrue(saved,session.status)
        }
        await WorldBackups.maintenance.waitUntilIdle()
        let backups = WorldBackups.list(document: scenario.world,isWorld: true,draft: scenario.draft)
        XCTAssertEqual(backups.count,WorldBackups.recentKept+1)
        let original = try XCTUnwrap(backups.last)
        let path = "playerdata/"+scenario.file.lastPathComponent
        XCTAssertEqual(try Data(contentsOf: original.copy(of: path)),scenario.original)
        for backup in backups { XCTAssertFalse(FileManager.default.fileExists(atPath: backup.copies.deletingLastPathComponent().appendingPathComponent("new").path)) }
    }
}
