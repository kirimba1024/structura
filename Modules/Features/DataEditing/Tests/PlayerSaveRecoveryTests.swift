import Concurrency
import DataEditing
import Diagnostics
import Document
import FileIO
import Formats
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Concurrency
@testable import WorldModel

@MainActor private final class PlayerIssueProbe: IssueSink {
    struct Entry { let text: String }
    let enabled = true
    private(set) var issues: [Entry] = []
    func report(_ text: String, code: String, operation: String?) { issues.append(Entry(text: text)) }
    func action(_ label: String, status: String, started: Double, details: @autoclosure () -> [String: String]) {}
    func loading(_ progress: LoadingProgress) {}
}

@MainActor final class PlayerSaveRecoveryTests: XCTestCase {
    func testAmbiguousInventoryRefusesRawSaveAndKeepsCurrentInputAndOriginalProfile() async throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested)
            defer { scenario.remove() }
            let items: [NBT] = [
                .compound(["Slot": .byte(0), "id": .string("minecraft:stone"), "count": .int(1), "empty": .list(type: 4, [])]),
                .compound(["Slot": .byte(0), "id": .string("minecraft:dirt"), "count": .int(1), "empty": .list(type: 8, [])]),
            ]
            let original = try NBTPath("Inventory").replacing(in: scenario.player.player, with: .list(type: 10, items))
            let root = nested ? try NBTPath("Data.Player").replacing(in: scenario.player.root, with: original) : original
            let bytes = try Deflater.encode(NBTWriter.encode(root), gzip: true)
            try bytes.write(to: scenario.file)
            let issues = PlayerIssueProbe()
            let players = PlayerSession(issues: issues)
            players.world = scenario.world
            await players.reload()
            await players.choose(scenario.player.id)
            let changed = try NBTPath("Inventory").replacing(in: original, with: .list(type: 10, Array(items.reversed())))
            let text = try SNBT.encode(changed)
            players.text = text
            let accepted = await players.save()
            XCTAssertFalse(accepted)
            XCTAssertEqual(players.text, text)
            XCTAssertFalse(players.hasUnsavedChanges)
            XCTAssertTrue(players.hasUnacceptedInput(for: scenario.player.id))
            XCTAssertTrue(players.savedFiles.isEmpty)
            XCTAssertEqual(try Data(contentsOf: scenario.file), bytes)
            XCTAssertTrue(issues.issues.contains { $0.text.contains("ambiguous inventory") })
            players.text = try SNBT.encode(NBTPath("CustomPlayer").replacing(in: original, with: .long(43)))
            let saved = await players.save()
            XCTAssertTrue(saved, players.status)
            let reopened = try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.id == scenario.player.id })
            XCTAssertEqual(reopened.player["Inventory"], .list(type: 10, items))
            XCTAssertEqual(reopened.player["CustomPlayer"], .long(43))
        }
    }

    func testPlayerEffectsAndAttributeModifiersKeepTypedDataThroughRawSave() async throws {
        let first = NBT.compound(["id": .string("minecraft:slowness"), "duration": .int(80), "test:history": .list(type: 4, [])])
        let duplicate = NBT.compound(["id": .string("minecraft:slowness"), "duration": .int(80), "test:history": .list(type: 8, [])])
        let speed = NBT.compound([
            "id": .string("minecraft:speed"), "duration": .int(100), "test:history": .list(type: 8, []), "test:long": .long(9_007_199_254_740_993),
        ])
        let changed = try NBTPath("duration").replacing(in: speed, with: .int(140))
        func modifier(_ id: String, amount: Double, tag: UInt8) -> NBT {
            .compound(["id": .string(id), "amount": .double(amount), "operation": .string("add_value"), "test:history": .list(type: tag, [])])
        }
        let low = modifier("test:low", amount: 0.5, tag: 4)
        let high = modifier("test:high", amount: 1, tag: 8)
        let revised = modifier("test:high", amount: 2, tag: 8)
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            let fields = try SaveWorldFixture.fields(scenario.player.player)
            func profile(_ effects: [NBT], modifiers: [NBT]) -> NBT {
                var value = fields
                value["active_effects"] = .list(type: 10, effects)
                value["attributes"] = .list(
                    type: 10,
                    [.compound(["id": .string("minecraft:generic.max_health"), "base": .double(20), "modifiers": .list(type: 10, modifiers)])])
                return .compound(value)
            }
            func root(_ value: NBT) throws -> NBT {
                try nested ? NBTPath("Data.Player").replacing(in: scenario.player.root, with: value) : value
            }
            let initial = profile([first, duplicate, speed], modifiers: [low, high])
            let original = try Deflater.encode(NBTWriter.encode(root(initial)), gzip: true)
            try original.write(to: scenario.file)
            let issues = PlayerIssueProbe()
            let players = PlayerSession(issues: issues)
            players.world = scenario.world
            await players.reload()
            await players.choose(scenario.player.id)

            let ambiguous = try SNBT.encode(profile([first, speed], modifiers: [low, high]))
            players.text = ambiguous
            let refused = await players.save()
            XCTAssertFalse(refused)
            XCTAssertEqual(players.text, ambiguous)
            XCTAssertTrue(issues.issues.contains { $0.text.contains("ambiguous changes to active_effects") })
            XCTAssertEqual(try Data(contentsOf: scenario.file), original)

            let expected = profile([changed], modifiers: [revised])
            players.text = try SNBT.encode(expected)
            let prepared = try await players.prepareInput(for: scenario.player.id)
            XCTAssertEqual(prepared.root, expected)
            let accepted = await players.save()
            XCTAssertTrue(accepted, players.status)
            let reopened = try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.id == scenario.player.id })
            XCTAssertEqual(reopened.player, expected)
            XCTAssertEqual(reopened.root, try root(expected))
        }
    }

    func testSaveAllKeepsASuccessfulWriteWhenCatalogReloadFails() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let gate = PlayerReloadFailureGate()
        let worker = WorkPool(name: "Save all reload failure", count: 1)
        let session = PlayerSession(load: { world in
            try await gate.beforeRead()
            return try await worker.run { try PlayerStorage.catalog(world) }
        })
        session.world = scenario.world
        await session.reload()
        session.text = try SNBT.encode(scenario.updated)
        let saving = Task { try await session.saveAll() }
        await gate.waitUntilHeld()
        await gate.release()
        try await saving.value
        XCTAssertTrue(session.status.contains("reloading failed"))
        XCTAssertEqual(session.savedFiles, [SavedFileChange(file: scenario.file)])
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertFalse(session.isSaving)
        try scenario.verify()
    }

    func testFailedSaveReportsItsProfileWhileCancellationDoesNotCreateAnIssue() async throws {
        for cancelled in [false, true] {
            let scenario = try PlayerSaveScenario(nested: false)
            defer { scenario.remove() }
            let issues = PlayerIssueProbe()
            let players = PlayerSession(
                issues: issues,
                write: { _, _ in
                    if cancelled { throw CancellationError() }
                    throw WorldError.invalid("Profile write is unavailable")
                })
            players.world = scenario.world
            await players.reload()
            await players.choose(scenario.player.id)
            players.text = try SNBT.encode(scenario.updated)
            let saved = await players.save()
            XCTAssertFalse(saved)
            XCTAssertTrue(players.hasUnsavedChanges)
            if cancelled {
                XCTAssertTrue(players.status.contains("cancelled"))
                XCTAssertTrue(issues.issues.isEmpty)
            } else {
                XCTAssertTrue(issues.issues.contains { $0.text.contains(scenario.player.id) && $0.text.contains("Profile write is unavailable") })
            }
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            XCTAssertTrue(players.savedFiles.isEmpty)
        }
    }

    func testSaveAllReadsTheCatalogOnceAndKeepsCompletedWritesIfTheNextSaveFails() async throws {
        for fails in [false, true] {
            let scenario = try PlayerSaveScenario(nested: false, rich: true)
            defer { scenario.remove() }
            let ids = [scenario.player.id, "22345678-1234-1234-1234-123456789abc", "32345678-1234-1234-1234-123456789abc"]
            let second = ids[1]
            let last = ids[2]
            let files = ids.map { scenario.file.deletingLastPathComponent().appendingPathComponent($0 + ".dat") }
            for file in files.dropFirst() { try scenario.original.write(to: file) }
            let calls = Mutex((reads: 0, writes: [String]()))
            let started = XCTestExpectation(description: "Second profile write started")
            let (held, release) = AsyncStream<Void>.makeStream()
            let worker = WorkPool(name: "Three profile saves", count: 1)
            let players = PlayerSession(
                worker: worker,
                load: { world in
                    try await worker.run {
                        calls.withLock { $0.reads += 1 }
                        return try PlayerStorage.catalog(world)
                    }
                },
                write: { player, text in
                    calls.withLock { $0.writes.append(player.id) }
                    if fails, player.id == second {
                        started.fulfill()
                        for await _ in held {}
                        throw WorldError.invalid("Second profile could not be saved")
                    }
                    return try await worker.run { try PlayerStorage.save(player, SNBT.decode(text).preservingEmptyListTypes(from: player.player)) }
                })
            players.world = scenario.world
            await players.reload()
            let key = try NBTPath("CustomPlayer")
            for (index, id) in ids.enumerated() {
                let chosen = await players.choose(id)
                XCTAssertTrue(chosen)
                players.text = try SNBT.encode(key.replacing(in: scenario.player.player, with: .long(Int64(43 + index))))
                try await players.acceptInventoryInput(for: id)
            }
            let newerText = try SNBT.encode(key.replacing(in: scenario.player.player, with: .long(47)))
            XCTAssertEqual(calls.withLock { $0.reads }, 1)
            let saving = Task { try await players.saveAll() }
            if fails {
                guard await XCTWaiter.fulfillment(of: [started], timeout: 5) == .completed else {
                    release.finish()
                    _ = await saving.result
                    XCTFail("The second profile should enter the writer")
                    continue
                }
                players.text = newerText
                release.finish()
                do {
                    try await saving.value
                    XCTFail("Save all should report the second profile failure")
                } catch { XCTAssertEqual(error.localizedDescription, "Second profile could not be saved") }
                XCTAssertEqual(calls.withLock { $0.reads }, 1)
                XCTAssertEqual(calls.withLock { $0.writes }, Array(ids.prefix(2)))
                XCTAssertEqual(players.savedFiles, [SavedFileChange(file: scenario.file)])
                XCTAssertFalse(players.hasUnsavedChanges(for: scenario.player.id))
                XCTAssertTrue(players.hasUnsavedChanges(for: second))
                XCTAssertTrue(players.hasUnsavedChanges(for: last))
                XCTAssertTrue(players.hasUnacceptedInput(for: last))
                XCTAssertEqual(players.text, newerText)
                for file in files.dropFirst() { XCTAssertEqual(try Data(contentsOf: file), scenario.original) }
            } else {
                release.finish()
                try await saving.value
                XCTAssertEqual(calls.withLock { $0.reads }, 2)
                XCTAssertEqual(calls.withLock { $0.writes }, ids)
                XCTAssertFalse(players.hasUnsavedChanges)
                XCTAssertFalse(players.hasUnacceptedInput)
            }
            XCTAssertEqual(players.chosen, last)
            let saved = try PlayerStorage.list(scenario.world)
            for (index, id) in ids.enumerated() {
                let player = try XCTUnwrap(saved.first { $0.id == id })
                let expected = fails && index > 0 ? 42 : 43 + index
                XCTAssertEqual(player.player["CustomPlayer"], .long(Int64(expected)))
                XCTAssertEqual(player.player["Foreign"], scenario.player.player["Foreign"])
            }
        }
    }

    func testCleanProfileDoesNotReachTheWriterWithAnotherDirtyProfileOrAfterPendingInputIsSaved() async throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            let otherID = "22345678-1234-1234-1234-123456789abc"
            let other = scenario.world.appendingPathComponent("playerdata/" + otherID + ".dat")
            try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard case .compound(var fields) = scenario.player.player else { return XCTFail("Player compound") }
            fields["DataVersion"] = .int(3955)
            let otherBytes = try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true)
            try otherBytes.write(to: other)
            let writes = Mutex([String]())
            let worker = WorkPool(name: "Profile write count", count: 1)
            let players = PlayerSession(write: { player, text in
                try await worker.run {
                    writes.withLock { $0.append(player.id) }
                    return try PlayerStorage.save(player, SNBT.decode(text).preservingEmptyListTypes(from: player.player))
                }
            })
            players.world = scenario.world
            await players.reload()
            await players.choose(scenario.player.id)
            let clean = await players.save()
            XCTAssertTrue(clean, players.status)
            XCTAssertTrue(writes.withLock { $0.isEmpty })
            await players.choose(otherID)
            players.text = players.text.replacingOccurrences(of: "42L", with: "43L")
            try await players.acceptInventoryInput(for: otherID)
            let otherDraft = players.text
            await players.choose(scenario.player.id)
            let stillClean = await players.save()
            XCTAssertTrue(stillClean, players.status)
            XCTAssertTrue(writes.withLock { $0.isEmpty })
            XCTAssertTrue(players.hasUnsavedChanges)
            XCTAssertEqual(players.documentText(for: otherID), otherDraft)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            let input = players.inventoryInput(for: scenario.player.id).editor(key: "Inventory", path: [], dataVersion: 3955)
            let stack = try XCTUnwrap(scenario.player.player["Inventory"]?.items.first { $0["Slot"] == .byte(3) })
            input.choose(3, entries: [3: stack])
            input.countText = "5"
            let quantitySaved = await players.save()
            XCTAssertTrue(quantitySaved, players.status)
            XCTAssertEqual(writes.withLock { $0 }, [scenario.player.id])
            let properties = players.propertyInput(for: scenario.player.id)
            await properties.refresh(players.text, player: true, dataVersion: 3955)
            let health = try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] })
            properties.edit("9.25", property: health)
            let propertiesSaved = await players.save()
            XCTAssertTrue(propertiesSaved, players.status)
            XCTAssertEqual(writes.withLock { $0 }, [scenario.player.id, scenario.player.id])
            let again = await players.save()
            XCTAssertTrue(again, players.status)
            XCTAssertEqual(writes.withLock { $0.count }, 2)
            let saved = try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.id == scenario.player.id })
            XCTAssertEqual(saved.player["Inventory"]?.items.first { $0["Slot"] == .byte(3) }?["count"], .int(5))
            XCTAssertEqual(saved.player["Health"], .float(9.25))
            XCTAssertEqual(saved.player["Foreign"], scenario.player.player["Foreign"])
            XCTAssertEqual(players.documentText(for: otherID), otherDraft)
            XCTAssertEqual(try Data(contentsOf: other), otherBytes)
        }
    }

    func testFailureAfterWritingTheProfileKeepsItsReceiptAndCanRetry() async throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            let fired = Mutex(false)
            let worker = WorkPool(name: "After profile installation", count: 1)
            let session = PlayerSession(write: { player, text in
                try await worker.run {
                    return try PlayerStorage.save(player, SNBT.decode(text).preservingEmptyListTypes(from: player.player)) { write in
                        try write.install()
                        let fails = fired.withLock { value in
                            if value { return false }
                            value = true
                            return true
                        }
                        if fails { throw WorldError.invalid("Injected failure after profile replacement") }
                    }
                }
            })
            session.world = scenario.world
            await session.reload()
            session.text = try SNBT.encode(scenario.updated)
            let saved = await session.save()
            XCTAssertFalse(saved)
            XCTAssertTrue(session.hasUnsavedChanges)
            XCTAssertTrue(session.hasUnsavedChanges(for: scenario.player.id))
            XCTAssertNil(session.saveRestriction(for: session.selected))
            XCTAssertEqual(session.savedFiles, [SavedFileChange(file: scenario.file)])
            XCTAssertEqual(session.selected?.digest, try DurableFile.digest(scenario.file))
            try scenario.verify()
            let retried = await session.save()
            XCTAssertTrue(retried, session.status)
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertEqual(session.saveRestriction(for: session.selected), "All player changes are saved")
            try scenario.verify()
        }
    }

    func testAnUneditableProfileKeepsHealthyPlayersAndItsFileIssue() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let file = scenario.file.deletingLastPathComponent().appendingPathComponent("22345678-1234-1234-1234-123456789abc.dat")
        guard case .compound(var root) = scenario.player.root else { return XCTFail() }
        root["mod:measurement"] = .double(.nan)
        let bytes = try Deflater.encode(NBTWriter.encode(.compound(root)), gzip: true)
        try bytes.write(to: file)
        XCTAssertEqual(try PlayerStorage.catalog(scenario.world).items.count, 2)
        let session = PlayerSession()
        session.world = scenario.world
        let loaded = await session.reload()
        XCTAssertTrue(loaded, session.status)
        XCTAssertEqual(session.players.map(\.id), [scenario.player.id])
        XCTAssertEqual(session.selected?.id, scenario.player.id)
        let selected = await session.choose("22345678-1234-1234-1234-123456789abc")
        XCTAssertFalse(selected)
        XCTAssertEqual(session.selected?.id, scenario.player.id)
        let issue = try XCTUnwrap(session.readIssues.first { $0.file.resolvingSymlinksInPath() == file.resolvingSymlinksInPath() })
        XCTAssertTrue(issue.description.contains(file.lastPathComponent))
        XCTAssertTrue(issue.message.contains("Alex"))
        XCTAssertTrue(issue.message.contains("Non-finite"))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testACompletedSaveCanBeSavedAgainWhenCatalogReloadFails() async throws {
        for nested in [false, true] {
            let scenario = try PlayerSaveScenario(nested: nested)
            defer { scenario.remove() }
            let reads = Mutex(0)
            let worker = WorkPool(name: "Player reload failure", count: 1)
            let session = PlayerSession(load: { world in
                try await worker.run {
                    let count = reads.withLock { value in
                        value += 1
                        return value
                    }
                    if count == 2 { throw WorldError.invalid("Catalog temporarily unavailable") }
                    return try PlayerStorage.catalog(world)
                }
            })
            session.world = scenario.world
            await session.reload()
            session.text = try SNBT.encode(scenario.updated)
            let saved = await session.save()
            XCTAssertTrue(saved, session.status)
            XCTAssertTrue(session.status.contains("reloading failed"))
            XCTAssertEqual(session.savedFiles, [SavedFileChange(file: scenario.file)])
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertEqual(session.selected?.digest, try DurableFile.digest(scenario.file))
            let updated = try InventoryEditing.update(scenario.updated, slot: 3, item: "minecraft:diamond", count: 13, dataVersion: 3955, key: "Inventory")
            session.text = try SNBT.encode(updated)
            let retried = await session.save()
            XCTAssertTrue(retried, session.status)
            XCTAssertFalse(session.hasUnsavedChanges)
            XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, updated)
            XCTAssertEqual(session.savedFiles.count, 1)
        }
    }

    func testSaveWritesAcceptedDataAndKeepsRawChangedDuringAcceptance() async throws {
        for saveAll in [false, true] {
            let scenario = try PlayerSaveScenario(nested: false, rich: true)
            defer { scenario.remove() }
            let session = PlayerSession()
            session.world = scenario.world
            await session.reload()
            let newer = try NBTPath("CustomPlayer").replacing(in: scenario.updated, with: .long(43))
            let newerText = try SNBT.encode(newer)
            session.text = try SNBT.encode(scenario.updated)
            session.acceptedChange = { [weak session] _ in session?.text = newerText }

            if saveAll {
                do {
                    try await session.saveAll()
                    XCTFail("Save all must report newer input still pending")
                } catch { XCTAssertEqual(error.localizedDescription, "Player data changed while saving") }
            } else {
                let saved = await session.save()
                XCTAssertTrue(saved, session.status)
            }
            try scenario.verify()
            XCTAssertTrue(session.text.utf8.elementsEqual(newerText.utf8))
            XCTAssertTrue(session.hasUnacceptedInput)
            XCTAssertFalse(session.hasUnsavedChanges)
        }
    }

    func testNewInputSurvivesReloadFailureAfterItsEarlierVersionWasSaved() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let gate = PlayerReloadFailureGate()
        let worker = WorkPool(name: "Delayed player reload", count: 1)
        let session = PlayerSession(load: { world in
            try await gate.beforeRead()
            return try await worker.run { try PlayerStorage.catalog(world) }
        })
        session.world = scenario.world
        await session.reload()
        session.text = try SNBT.encode(scenario.updated)
        let saving = Task { await session.save() }
        await gate.waitUntilHeld()
        let updated = try InventoryEditing.update(scenario.updated, slot: 3, item: "minecraft:diamond", count: 14, dataVersion: 3955, key: "Inventory")
        let text = try SNBT.encode(updated)
        session.text = text
        await gate.release()
        let saved = await saving.value
        XCTAssertTrue(saved, session.status)
        XCTAssertEqual(session.text, text)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertTrue(session.hasUnacceptedInput(for: scenario.player.id))
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, scenario.updated)
        let reloaded = await session.reload()
        XCTAssertTrue(reloaded)
        XCTAssertEqual(session.text, text)
        let retried = await session.save()
        XCTAssertTrue(retried, session.status)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, updated)
    }
}

private actor PlayerReloadFailureGate {
    private var reads = 0
    private var held: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func beforeRead() async throws {
        reads += 1
        guard reads == 2 else { return }
        await withCheckedContinuation {
            held = $0
            for waiter in waiters { waiter.resume() }
            waiters.removeAll()
        }
        throw WorldError.invalid("Catalog temporarily unavailable")
    }

    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        held?.resume()
        held = nil
    }
}
