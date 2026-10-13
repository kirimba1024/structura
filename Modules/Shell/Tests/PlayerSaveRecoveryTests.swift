import TestSupport
import DataEditing
import Voxel
import Meshing
import MapsCore
import FileIO
import WorldModel
import Concurrency
import Formats
import Document
import WorldFiles
@testable import Concurrency
@testable import WorldModel
import XCTest
import Synchronization
@testable import Shell

@MainActor final class PlayerSaveRecoveryTests: XCTestCase {
    func testFailureAfterWritingTheProfileKeepsItsReceiptAndCanRetry() async throws {
        for nested in [false,true] {
            let scenario = try PlayerSaveScenario(nested: nested,rich: true); defer { scenario.remove() }
            let fired = Mutex(false),worker = WorkPool(name: "After profile installation",count: 1)
            let session = PlayerSession(write: { player,text in
                try await worker.run {
                    return try PlayerStorage.save(player,SNBT.decode(text).preservingEmptyListTypes(from: player.player)) { write in
                        try write.install()
                        let fails = fired.withLock { value in if value { return false }; value = true; return true }
                        if fails { throw WorldError.invalid("Injected failure after profile replacement") }
                    }
                }
            })
            session.world = scenario.world
            await session.reload()
            session.text = try SNBT.encode(scenario.updated)
            let saved = await session.save()
            XCTAssertFalse(saved); XCTAssertTrue(session.hasUnsavedChanges)
            XCTAssertEqual(session.savedFiles,[SavedFileChange(file: scenario.file)])
            XCTAssertEqual(session.selected?.digest,try DurableFile.digest(scenario.file))
            try scenario.verify()
            let retried = await session.save()
            XCTAssertTrue(retried,session.status); XCTAssertFalse(session.hasUnsavedChanges)
            try scenario.verify()
        }
    }

    func testAnUneditableProfileKeepsHealthyPlayersAndItsFileIssue() async throws {
        let scenario = try PlayerSaveScenario(nested: false); defer { scenario.remove() }
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        guard case .compound(var root) = scenario.player.root else { return XCTFail() }
        root["mod:measurement"] = .double(.nan)
        let bytes = try Deflater.encode(NBTWriter.encode(.compound(root)),gzip: true)
        try bytes.write(to: file)
        XCTAssertEqual(try PlayerStorage.catalog(scenario.world).items.count,2)
        let session = PlayerSession()
        session.world = scenario.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded,session.status)
        XCTAssertEqual(session.players.map(\.id),[scenario.player.id])
        XCTAssertEqual(session.selected?.id,scenario.player.id)
        let selected = await session.choose("22345678-1234-1234-1234-123456789abc")
        XCTAssertFalse(selected)
        XCTAssertEqual(session.selected?.id,scenario.player.id)
        let issue = try XCTUnwrap(session.readIssues.first { $0.file.resolvingSymlinksInPath() == file.resolvingSymlinksInPath() })
        XCTAssertTrue(issue.description.contains(file.lastPathComponent))
        XCTAssertTrue(issue.message.contains("Alex")); XCTAssertTrue(issue.message.contains("Non-finite"))
        XCTAssertEqual(try Data(contentsOf: file),bytes)
        XCTAssertEqual(try Data(contentsOf: scenario.file),scenario.original)
    }

    func testACompletedSaveCanBeSavedAgainWhenCatalogReloadFails() async throws {
        for nested in [false,true] {
            let scenario = try PlayerSaveScenario(nested: nested); defer { scenario.remove() }
            let reads = Mutex(0),worker = WorkPool(name: "Player reload failure",count: 1)
            let session = PlayerSession(load: { world in
                try await worker.run {
                    let count = reads.withLock { value in value += 1; return value }
                    if count == 2 { throw WorldError.invalid("Catalog temporarily unavailable") }
                    return try PlayerStorage.catalog(world)
                }
            })
            session.world = scenario.world
            await session.reload()
            session.text = try SNBT.encode(scenario.updated)
            let saved = await session.save()
            XCTAssertTrue(saved,session.status)
            XCTAssertTrue(session.status.contains("reloading failed"))
            XCTAssertEqual(session.savedFiles,[SavedFileChange(file: scenario.file)])
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertEqual(session.selected?.digest,try DurableFile.digest(scenario.file))
            let updated = try InventoryEditing.update(scenario.updated,slot: 3,item: "minecraft:diamond",count: 13,dataVersion: 3955,key: "Inventory")
            session.text = try SNBT.encode(updated)
            let retried = await session.save()
            XCTAssertTrue(retried,session.status)
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player,updated)
            XCTAssertEqual(session.savedFiles.count,1)
        }
    }

    func testNewInputSurvivesReloadFailureAfterItsEarlierVersionWasSaved() async throws {
        let scenario = try PlayerSaveScenario(nested: false,rich: true); defer { scenario.remove() }
        let gate = PlayerReloadFailureGate()
        let worker = WorkPool(name: "Delayed player reload",count: 1)
        let session = PlayerSession(load: { world in
            try await gate.beforeRead()
            return try await worker.run { try PlayerStorage.catalog(world) }
        })
        session.world = scenario.world
        await session.reload()
        session.text = try SNBT.encode(scenario.updated)
        let saving = Task { await session.save() }
        await gate.waitUntilHeld()
        let updated = try InventoryEditing.update(scenario.updated,slot: 3,item: "minecraft:diamond",count: 14,dataVersion: 3955,key: "Inventory")
        let text = try SNBT.encode(updated)
        session.text = text
        await gate.release()
        let saved = await saving.value
        XCTAssertTrue(saved,session.status)
        XCTAssertEqual(session.text,text); XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player,scenario.updated)
        let reloaded = await session.reload()
        XCTAssertTrue(reloaded); XCTAssertEqual(session.text,text)
        let retried = await session.save()
        XCTAssertTrue(retried,session.status)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player,updated)
    }
}

private actor PlayerReloadFailureGate {
    private var reads = 0
    private var held: CheckedContinuation<Void,Never>?
    private var waiters: [CheckedContinuation<Void,Never>] = []

    func beforeRead() async throws {
        reads += 1
        guard reads == 2 else { return }
        await withCheckedContinuation { held = $0; waiters.forEach { $0.resume() }; waiters.removeAll() }
        throw WorldError.invalid("Catalog temporarily unavailable")
    }

    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() { held?.resume(); held = nil }
}
