import Concurrency
import DataEditing
import Formats
import WorldModel
import XCTest

@MainActor final class InventoryPendingUpdateTests: XCTestCase {
    func testEquipmentUsesTheSamePendingInputAcceptanceAndKeepsTheDocumentSchema() async throws {
        for version in [3700, 3955, 4325] {
            let inputs = InventoryInputSession()
            let path: [NBTPath.Component] = [.key("Entities"), .index(0)]
            let editor = inputs.editor(key: "", path: path, dataVersion: version, equipment: true)
            var text = "{Entities:[{id:'minecraft:zombie',Custom:42L}]}"
            editor.reconcile(entries: [:], owner: try InventoryOwner(root: SNBT.decode(text), path: path))
            editor.choose(0, entries: [:])
            editor.item = "minecraft:diamond_sword"
            editor.countText = "3"
            XCTAssertTrue(inputs.hasChanges)
            try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            let entity = try SNBT.decode(text)["Entities"]!.items[0]
            let item = version >= 4325 ? entity["equipment"]?["mainhand"] : entity["HandItems"]?.items[0]
            XCTAssertEqual(item?["id"], .string("minecraft:diamond_sword"))
            XCTAssertEqual(ItemStackSchema.countTag(in: item), version < 3837 ? .byte(3) : .int(3))
            XCTAssertEqual(entity["Custom"], .long(42))
            XCTAssertNil(item?["Slot"])
            XCTAssertFalse(inputs.hasChanges)
        }
    }
    private let stack: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(7), "Custom": .long(99)])
    private let other: NBT = .compound(["Slot": .byte(1), "id": .string("minecraft:stone"), "count": .int(2)])

    func testPendingRemovalIsDirtyAndAcceptanceWaitsForItIncludingNewInput() async throws {
        for newInput in [false, true] {
            let inputs = InventoryInputSession()
            let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
            var text = try inventory()
            editor.choose(0, entries: [0: stack, 1: other])
            let (gate, holding) = await holdWorker()
            defer {
                gate.signal()
                editor.cancel()
            }
            editor.update(0, source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
            XCTAssertFalse(editor.hasInputChanges)
            XCTAssertTrue(inputs.hasChanges)
            XCTAssertEqual(inputs.snapshot.count, 1)
            if newInput { editor.countText = "9" }
            let began = expectation(description: "Accept inventory requested")
            var accepted = false
            let accepting = Task {
                began.fulfill()
                try await inputs.acceptAll(current: { text }, accept: { text = $0 })
                accepted = true
            }
            await fulfillment(of: [began], timeout: 5)
            XCTAssertFalse(accepted)
            gate.signal()
            try await holding.value
            try await accepting.value
            let root = try SNBT.decode(text)
            let entries = root["Items"]!.items
            XCTAssertEqual(entries.first { $0["Slot"] == .byte(0) }?["count"], newInput ? .int(9) : nil)
            XCTAssertEqual(entries.first { $0["Slot"] == .byte(1) }, other)
            XCTAssertEqual(root["Foreign"], .longs([0, UInt64.max]))
            XCTAssertFalse(inputs.hasChanges)
            XCTAssertTrue(accepted)
        }
    }

    func testFailedPendingUpdateStopsAcceptanceWithoutChangingTheDraft() async throws {
        for failure in ["invalid", "delivery", "changed"] {
            let inputs = InventoryInputSession()
            let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
            var text = try inventory()
            editor.choose(0, entries: [0: stack, 1: other])
            let (gate, holding) = await holdWorker()
            defer {
                gate.signal()
                editor.cancel()
            }
            editor.update(
                failure == "invalid" ? 128 : 0, source: text, key: "Items", path: [], dataVersion: 3955,
                acceptance: "", current: { text }, accept: { if failure != "delivery" { text = $0 } })
            let began = expectation(description: "Acceptance waits for failure")
            let accepting = Task {
                began.fulfill()
                do {
                    try await inputs.acceptAll(current: { text }, accept: { _ in })
                    return false
                } catch { return true }
            }
            await fulfillment(of: [began], timeout: 5)
            if failure == "changed" { text += " " }
            gate.signal()
            try await holding.value
            let failed = await accepting.value
            XCTAssertTrue(failed)
            XCTAssertEqual(try SNBT.decode(text)["Items"]?.items, [stack, other])
            XCTAssertFalse(editor.message.isEmpty)
            XCTAssertFalse(editor.busy)
        }
    }

    func testSeveralAcceptorsReceiveTheSamePendingUpdateResult() async throws {
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        var text = try inventory()
        editor.choose(0, entries: [0: stack, 1: other])
        let (gate, holding) = await holdWorker()
        defer {
            gate.signal()
            editor.cancel()
        }
        editor.update(0, source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
        let began = expectation(description: "Both acceptors wait for the same removal")
        began.expectedFulfillmentCount = 2
        let accepting = (0..<2).map { _ in
            Task {
                began.fulfill()
                try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            }
        }
        await fulfillment(of: [began], timeout: 5)
        gate.signal()
        try await holding.value
        for task in accepting { try await task.value }
        XCTAssertEqual(try SNBT.decode(text)["Items"]?.items, [other])
        XCTAssertFalse(inputs.hasChanges)
    }

    func testCancellationStopsWaitingAcceptanceAndKeepsNewInput() async throws {
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        var text = try inventory()
        let original = text
        editor.choose(0, entries: [0: stack, 1: other])
        let (gate, holding) = await holdWorker()
        defer {
            gate.signal()
            editor.cancel()
        }
        editor.update(0, source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
        let began = expectation(description: "Acceptance before cancellation")
        let finished = expectation(description: "Cancellation releases acceptance")
        let accepting = Task {
            began.fulfill()
            defer { finished.fulfill() }
            do {
                try await inputs.acceptAll(current: { text }, accept: { text = $0 })
                return false
            } catch is CancellationError { return true } catch { return false }
        }
        await fulfillment(of: [began], timeout: 5)
        editor.countText = "9"
        editor.cancel()
        await fulfillment(of: [finished], timeout: 5)
        gate.signal()
        try await holding.value
        let cancelled = await accepting.value
        XCTAssertTrue(cancelled)
        XCTAssertEqual(text, original)
        XCTAssertEqual(editor.countText, "9")
        XCTAssertTrue(inputs.hasChanges)
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        XCTAssertEqual(try SNBT.decode(text)["Items"]?.items.first?["count"], .int(9))
    }

    func testOldDiscardSnapshotCannotCancelANewerRemoval() async throws {
        let drafts = NBTDraftSession()
        let target = NBTDraftSession.Target.block(.zero)
        let text = try inventory()
        let draft = drafts.install(target, revision: 0, text: text, reload: false)
        let editor = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(0, entries: [0: stack, 1: other])
        editor.countText = "3"
        let old = try XCTUnwrap(drafts.pending.first)
        let (gate, holding) = await holdWorker()
        defer {
            gate.signal()
            editor.cancel()
        }
        editor.update(
            0, source: text, key: "Items", path: [], dataVersion: 3955,
            acceptance: "", current: { drafts.blockText }, accept: { drafts.blockText = $0 })
        XCTAssertEqual(drafts.dirtyCount, 1)
        XCTAssertFalse(drafts.discard(old))
        XCTAssertTrue(drafts.discard(try XCTUnwrap(drafts.pending.first)))
        gate.signal()
        try await holding.value
        await editor.waitUntilIdle()
        XCTAssertFalse(drafts.isDirty)
        XCTAssertEqual(drafts.blockText, text)
    }

    func testReadOnlyItemCopyDoesNotMakeACleanInventoryDirty() async throws {
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: [], dataVersion: 3955)
        let text = try inventory()
        editor.choose(0, entries: [0: stack, 1: other])
        let (gate, holding) = await holdWorker()
        defer {
            gate.signal()
            editor.cancel()
        }
        editor.copyItem(source: text, key: "Items", path: [], dataVersion: 3955, current: { text }, accept: { _ in true })
        XCTAssertTrue(editor.busy)
        XCTAssertFalse(inputs.hasChanges)
        XCTAssertTrue(inputs.snapshot.isEmpty)
        editor.cancel()
        gate.signal()
        try await holding.value
        await editor.waitUntilIdle()
    }

    private func inventory() throws -> String {
        try SNBT.encode(.compound(["Items": .list(type: 10, [stack, other]), "Foreign": .longs([0, UInt64.max])]))
    }

    private func holdWorker() async -> (DispatchSemaphore, Task<Void, Error>) {
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Inventory worker held")
        let holding = Task {
            try await InventoryInputSession.worker.run {
                started.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        return (gate, holding)
    }
}
