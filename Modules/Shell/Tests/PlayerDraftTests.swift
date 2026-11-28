import Combine
import Concurrency
import DataEditing
import Formats
import Meshing
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

@MainActor final class PlayerDraftTests: XCTestCase {
    func testSaveAllPreservesTheFailedOperationsErrorAndTheFirstPlayersReceipt() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let second = try secondPlayer(scenario)
        let writes = Mutex([String]())
        let worker = WorkPool(name: "Partial player save all", count: 1)
        let session = PlayerSession(write: { player, text in
            writes.withLock { $0.append(player.id) }
            if player.id == second.id { throw PlayerDraftSaveFailure.unavailable }
            return try await worker.run { try PlayerStorage.save(player, SNBT.decode(text)) }
        })
        session.world = scenario.world
        await session.reload()
        await session.choose(scenario.player.id)
        session.text = try SNBT.encode(scenario.updated)
        try await session.acceptInventoryInput(for: scenario.player.id)
        await session.choose(second.id)
        session.text = session.text.replacingOccurrences(of: "42L", with: "43L")
        do {
            try await session.saveAll()
            XCTFail("The second profile must fail")
        } catch { XCTAssertEqual(error as? PlayerDraftSaveFailure, .unavailable) }
        XCTAssertEqual(writes.withLock { $0 }, [scenario.player.id, second.id])
        XCTAssertEqual(session.savedFiles.map(\.file), [scenario.file])
        XCTAssertFalse(session.hasUnsavedChanges(for: scenario.player.id))
        XCTAssertTrue(session.hasUnsavedChanges(for: second.id))
        XCTAssertEqual(session.chosen, second.id)
        XCTAssertFalse(session.isSaving)
        try scenario.verify()
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first { $0.id == second.id }?.player, second.player)
    }

    func testSaveAllPreservesCancellationAndKeepsTheUnsavedProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = PlayerSession(write: { _, _ in throw CancellationError() })
        session.world = scenario.world
        await session.reload()
        session.text = try SNBT.encode(scenario.updated)
        do {
            try await session.saveAll()
            XCTFail("The writer must cancel")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertTrue(session.savedFiles.isEmpty)
        XCTAssertFalse(session.isSaving)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testConcurrentSavesCoalesceTheSameProfileAndStillSaveADifferentProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let second = try secondPlayer(scenario, distinct: true)
        let started = expectation(description: "First player save held")
        let duplicateStarted = expectation(description: "Duplicate save requested")
        let secondStarted = expectation(description: "Second player save requested")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let writes = Mutex([String]())
        let writer = WorkPool(name: "Concurrent player saves", count: 1)
        let session = PlayerSession(write: { player, text in
            return try await writer.run {
                writes.withLock { $0.append(player.id) }
                if player.id == scenario.player.id {
                    started.fulfill()
                    release.wait()
                }
                return try PlayerStorage.save(player, SNBT.decode(text).preservingEmptyListTypes(from: player.player))
            }
        })
        session.world = scenario.world
        await session.reload()
        await session.choose(second.id)
        await session.choose(scenario.player.id)
        session.text = try SNBT.encode(scenario.updated)
        let firstSave = Task { await session.save() }
        await fulfillment(of: [started], timeout: 5)
        let duplicate = Task {
            duplicateStarted.fulfill()
            return await session.save()
        }
        await fulfillment(of: [duplicateStarted], timeout: 5)
        await session.choose(second.id)
        session.text = session.text.replacingOccurrences(of: "84L", with: "85L")
        let secondSave = Task {
            secondStarted.fulfill()
            return await session.save()
        }
        await fulfillment(of: [secondStarted], timeout: 5)
        release.signal()
        let firstResult = await firstSave.value
        let duplicateResult = await duplicate.value
        let secondResult = await secondSave.value
        XCTAssertTrue(firstResult)
        XCTAssertTrue(duplicateResult)
        XCTAssertTrue(secondResult, session.status)
        XCTAssertEqual(writes.withLock { $0 }, [scenario.player.id, second.id])
        XCTAssertEqual(session.chosen, second.id)
        XCTAssertFalse(session.hasUnsavedChanges)
        let players = try PlayerStorage.list(scenario.world)
        XCTAssertEqual(players.first { $0.id == scenario.player.id }?.player, scenario.updated)
        guard case .compound(var expected) = second.player else { return XCTFail("Second player compound") }
        expected["CustomPlayer"] = .long(85)
        XCTAssertEqual(players.first { $0.id == second.id }?.player, .compound(expected))
    }

    private func secondPlayer(_ scenario: PlayerSaveScenario, distinct: Bool = false) throws -> PlayerData {
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        if distinct {
            guard case .compound(var fields) = scenario.player.player else { throw WorldError.invalid("Player compound") }
            fields["Name"] = .string("Blake")
            fields["Pos"] = .list(type: 6, [.double(-20.75), .double(82.125), .double(3.5)])
            fields["CustomPlayer"] = .long(84)
            try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true).write(to: file)
        } else {
            try scenario.original.write(to: file)
        }
        return try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.file.lastPathComponent == file.lastPathComponent })
    }

    private func session(_ scenario: PlayerSaveScenario) async -> PlayerSession {
        let session = PlayerSession()
        session.world = scenario.world
        await session.reload()
        await session.choose(scenario.player.id)
        return session
    }

    func testChoosingReopeningAndRefreshingKeepEachPlayersAppliedChanges() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let second = try secondPlayer(scenario)
        let session = await session(scenario)
        let firstText = try SNBT.encode(scenario.updated)
        session.text = firstText
        await session.choose(scenario.player.id)
        XCTAssertEqual(session.text, firstText)
        try await session.acceptInventoryInput(for: scenario.player.id)
        await session.choose(second.id)
        let secondText = session.text.replacingOccurrences(of: "42L", with: "43L")
        session.text = secondText
        try await session.acceptInventoryInput(for: second.id)
        await session.choose(scenario.player.id)
        await session.loadIfNeeded()
        await session.reload()
        XCTAssertEqual(session.text, firstText)
        await session.choose(second.id)
        XCTAssertEqual(session.text, secondText)
        XCTAssertTrue(session.hasUnsavedChanges)
        await session.refreshCatalog(revertingChanges: true)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(try SNBT.decode(session.text), second.player)
    }

    func testReloadKeepsTheOriginalDigestForAnUnsavedDraftAndRefusesExternalOverwrite() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = await session(scenario)
        session.text = session.text.replacingOccurrences(of: "42L", with: "43L")
        let text = session.text
        let external = try Deflater.encode(NBTWriter.encode(scenario.updated), gzip: true)
        try external.write(to: scenario.file)
        await session.reload()
        XCTAssertEqual(session.text, text)
        XCTAssertEqual(session.selected?.digest, scenario.player.digest)
        let saved = await session.save()
        XCTAssertFalse(saved)
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertTrue(session.status.contains("outside Structura"))
        XCTAssertEqual(try Data(contentsOf: scenario.file), external)
    }

    func testSaveAllWritesAppliedProfilesAndCurrentInputWithoutChangingTheChosenPlayer() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let second = try secondPlayer(scenario)
        let session = await session(scenario)
        session.text = try SNBT.encode(scenario.updated)
        try await session.acceptInventoryInput(for: scenario.player.id)
        await session.choose(second.id)
        session.text = session.text.replacingOccurrences(of: "42L", with: "43L")
        var choices: [String?] = []
        let observation = session.$chosen.sink { choices.append($0) }
        defer { observation.cancel() }
        try await session.saveAll()
        XCTAssertFalse(choices.isEmpty)
        XCTAssertTrue(choices.allSatisfy { $0 == second.id }, "Save all changed the selected player: \(choices)")
        XCTAssertEqual(session.chosen, second.id)
        XCTAssertFalse(session.hasUnsavedChanges)
        let players = try PlayerStorage.list(scenario.world)
        XCTAssertEqual(players.first { $0.id == scenario.player.id }?.player, scenario.updated)
        XCTAssertEqual(players.first { $0.id == second.id }?.player["CustomPlayer"], .long(43))
    }

    func testPlayerTextSavePreservesEmptyListsAtEveryDepth() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        guard case .compound(var fields) = scenario.player.player else { return XCTFail() }
        fields["EmptyCompounds"] = .list(type: 10, [])
        fields["Nested"] = .compound(["EmptyLongs": .list(type: 4, [])])
        fields["Inventory"] = .list(type: 10, [])
        let original = NBT.compound(fields)
        try Deflater.encode(NBTWriter.encode(original), gzip: true).write(to: scenario.file)
        let session = await session(scenario)
        session.text = session.text.replacingOccurrences(of: "42L", with: "43L")
        let saved = await session.save()
        XCTAssertTrue(saved, session.status)
        let restored = try XCTUnwrap(PlayerStorage.list(scenario.world).first).player
        XCTAssertEqual(restored["EmptyCompounds"], original["EmptyCompounds"])
        XCTAssertEqual(restored["Nested"], original["Nested"])
        XCTAssertEqual(restored["Inventory"], original["Inventory"])
        XCTAssertEqual(restored["CustomPlayer"], .long(43))
    }

    func testUnknownVersionCannotCreateAPlayerSaveTransaction() throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let source = scenario.player
        let unknown = PlayerData(
            id: source.id, name: source.name, file: source.file, world: source.world, nested: source.nested, root: source.root, player: source.player,
            digest: source.digest, dataVersion: 0)
        XCTAssertThrowsError(try PlayerStorage.save(unknown, scenario.updated))
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testRepeatedPlayerSavesKeepOnlyTheCurrentProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = await session(scenario)
        for index in 0..<12 {
            session.text = session.text.replacingOccurrences(of: "\(42+index)L", with: "\(43+index)L")
            let saved = await session.save()
            XCTAssertTrue(saved, session.status)
        }
        let saved = try XCTUnwrap(PlayerStorage.list(scenario.world).first).player
        XCTAssertEqual(saved["CustomPlayer"], .long(54))
        XCTAssertFalse(FileManager.default.fileExists(atPath: scenario.world.appendingPathComponent(".structura").path))
    }
}

private enum PlayerDraftSaveFailure: Error, Equatable { case unavailable }
