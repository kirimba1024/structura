import Concurrency
import DataEditing
import Document
import Formats
import Foundation
import Synchronization
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class NBTExactDraftTests: XCTestCase {
    private let composed = "{Foreign:'\u{e9}'}"
    private let decomposed = "{Foreign:'e\u{301}'}"

    func testRawHistoryAndDiscardDistinguishCanonicalUnicodeSpellings() throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        _ = drafts.install(target, revision: 0, text: composed, reload: false)
        drafts.blockText = decomposed
        XCTAssertTrue(drafts.isDirty)
        let captured = try XCTUnwrap(drafts.capture(target))
        let history = drafts.historyState
        drafts.blockText = composed
        XCTAssertFalse(drafts.discard(captured))
        XCTAssertNotEqual(history, drafts.historyState)
        drafts.restoreHistory(history, revision: 1)
        XCTAssertTrue(drafts.blockText.utf8.elementsEqual(decomposed.utf8))
        XCTAssertTrue(drafts.isDirty)
    }

    func testFieldsReparseExactInputAndKeepUnicodeOnlyEditsPending() async throws {
        let fields = NBTFieldSession(worker: WorkPool(name: "Exact NBT fields", count: 1))
        await fields.refresh(composed, search: "")
        let previous = fields.rootID
        await fields.refresh(decomposed, search: "")
        XCTAssertNotEqual(fields.rootID, previous)
        XCTAssertTrue(fields.root?["Foreign"]?.text?.utf8.elementsEqual("e\u{301}".utf8) == true)
        let tree = NBTTreeInput()
        let value = NBT.string("\u{e9}")
        tree.choose(NBTOutline.row(value, path: [.key("Foreign")]), value: value, source: composed)
        tree.field?.draft = "'e\u{301}'"
        XCTAssertTrue(tree.hasChanges)
        var current = decomposed
        do {
            try await tree.acceptAll(worker: WorkPool(name: "Exact NBT input", count: 1), current: { current }, accept: { current = $0 })
            XCTFail("An older field replaced a different byte spelling")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertTrue(current.utf8.elementsEqual(decomposed.utf8))
        XCTAssertTrue(tree.hasChanges)
    }

    func testLateInventoryUpdateCannotReplaceNewRawWithCanonicalUnicodeDifferences() async throws {
        let worker = WorkPool(name: "Exact inventory source", count: 1)
        let editor = InventorySlotSession(worker: worker)
        var text = "{Foreign:'\u{e9}',Items:[{Slot:0b,id:'minecraft:stone',count:1}]}"
        let document = try SNBT.decode(text)
        editor.reconcile(entries: [0: try XCTUnwrap(document["Items"]?.items.first)], owner: try InventoryOwner(root: document, path: []))
        editor.countText = "9"
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Inventory worker held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
        let newer = "{Foreign:'e\u{301}',Items:[{Slot:0b,id:'minecraft:stone',count:1}]}"
        text = newer
        gate.signal()
        try await holding.value
        await editor.waitUntilIdle()
        XCTAssertTrue(text.utf8.elementsEqual(newer.utf8))
        XCTAssertEqual(editor.countText, "9")
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("changed"), editor.message)
    }

    func testPlayerHistoryRestoresTypedInputWithoutReplacingTheCurrentFileBaseline() async throws {
        let (session, id) = try await playerSession()
        let original = session.text
        let source = try XCTUnwrap(session.documentData(for: id))
        let restored = try NBTPath("Inventory").replacing(in: source.player, with: .list(type: 3, []))
        XCTAssertTrue(session.replaceData(id, expected: original, text: original, typeSource: restored))
        let history = session.historyState
        session.text = try SNBT.encode(NBTPath("Health").replacing(in: restored, with: .float(7)))
        session.restoreHistory(history)
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertEqual(session.documentData(for: id)?.player["Inventory"], .list(type: 3, []))
        let saved = await session.save(id)
        XCTAssertTrue(saved)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(session.selected?.player["Inventory"], .list(type: 3, []))
        session.text = session.text + " "
        session.restoreHistory(history)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(session.selected?.player["Inventory"], .list(type: 3, []))
    }

    func testPlayerDraftFreshnessUsesExactBytes() async throws {
        let (session, id) = try await playerSession()
        let accepted = session.text
        session.text = composed
        let before = session.historyState
        let request = session.supportRequest(for: id)
        session.text = decomposed
        XCTAssertFalse(session.replaceData(id, expected: composed, text: "{}"))
        XCTAssertEqual(before, session.historyState)
        XCTAssertNotEqual(request, session.supportRequest(for: id))
        XCTAssertTrue(session.text.utf8.elementsEqual(decomposed.utf8))
        session.restoreHistory(before)
        XCTAssertTrue(session.text.utf8.elementsEqual(accepted.utf8))
        XCTAssertFalse(session.hasUnacceptedInput)
    }

    func testSwitchingPlayersDiscardsCanonicalUnicodeOnlyRawInput() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        var fields = try SaveWorldFixture.fields(scenario.player.root)
        fields["Foreign"] = .string("\u{e9}")
        let original = try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true)
        try original.write(to: scenario.file)
        let otherID = "22345678-1234-1234-1234-123456789abc"
        let otherFile = scenario.file.deletingLastPathComponent().appendingPathComponent(otherID + ".dat")
        try scenario.original.write(to: otherFile)

        let session = PlayerSession()
        session.world = scenario.world
        await session.reload()
        let initiallySelected = await session.choose(scenario.player.id)
        XCTAssertTrue(initiallySelected)
        let accepted = session.text
        let unaccepted = accepted.replacingOccurrences(of: "\u{e9}", with: "e\u{301}", options: .literal)
        XCTAssertFalse(unaccepted.utf8.elementsEqual(accepted.utf8))
        session.text = unaccepted
        XCTAssertTrue(session.hasUnacceptedInput)
        let switched = await session.choose(otherID)
        XCTAssertTrue(switched)
        let returned = await session.choose(scenario.player.id)
        XCTAssertTrue(returned)
        XCTAssertTrue(session.text.utf8.elementsEqual(accepted.utf8))
        XCTAssertFalse(session.hasUnacceptedInput)
        XCTAssertFalse(session.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), original)
    }

    private func playerSession() async throws -> (PlayerSession, String) {
        let world = URL(fileURLWithPath: "/in-memory/exact-player")
        let root: NBT = .compound(["Health": .float(20), "Inventory": .list(type: 10, [])])
        let player = PlayerData(
            id: "player", name: "Player", file: world.appendingPathComponent("player.dat"), world: world, nested: false,
            root: root, player: root, digest: Data([1]), dataVersion: 3955)
        let stored = Mutex(player)
        let session = PlayerSession(
            load: { _ in FileCatalog(items: [stored.withLock { $0 }]) },
            write: { player, text in
                let updated = player.replacing(try SNBT.decode(text).preservingEmptyListTypes(from: player.player))
                stored.withLock { $0 = updated }
                return updated
            })
        session.world = world
        await session.reload()
        let selected = await session.choose(player.id)
        XCTAssertTrue(selected)
        return (session, player.id)
    }
}
