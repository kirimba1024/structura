import Concurrency
import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@testable import Concurrency
@testable import WorldModel

@MainActor final class InventorySlotSessionTests: XCTestCase {
    func testRejectedQuantityKeepsTheInputAndSourceThenAcceptsTheVersionBoundaryAndRemoval() async throws {
        for (version, maximum, key) in [(3700, 127, "Count"), (3955, 99, "count")] {
            let tag: NBT = version == 3700 ? .byte(1) : .int(1)
            let root = NBT.compound([
                "id": .string("minecraft:chest"),
                "Items": .list(
                    type: 10,
                    [
                        .compound([
                            "Slot": .byte(0), "id": .string("minecraft:diamond"), key: tag, "foreign": .long(42),
                        ])
                    ]),
            ])
            var text = try SNBT.encode(root)
            let original = text
            let editor = InventorySlotSession(worker: WorkPool(name: "Quantity bounds", count: 1))
            editor.choose(0, entries: try entries(text))
            editor.countText = String(maximum + 1)
            editor.acceptInput(source: text, key: "Items", path: [], dataVersion: version, acceptance: "", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertEqual(text, original)
            XCTAssertEqual(editor.countText, String(maximum + 1))
            XCTAssertTrue(editor.hasInputChanges)
            XCTAssertTrue(editor.message.contains(String(maximum)), editor.message)
            editor.countText = String(maximum)
            editor.acceptInput(source: text, key: "Items", path: [], dataVersion: version, acceptance: "", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            let stack = try XCTUnwrap(entries(text)[0])
            XCTAssertEqual(ItemStackSchema.countTag(in: stack)?.integer, maximum)
            XCTAssertEqual(stack["foreign"], .long(42))
            XCTAssertFalse(editor.hasInputChanges, editor.message)
            editor.countText = "0"
            editor.acceptInput(source: text, key: "Items", path: [], dataVersion: version, acceptance: "", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertTrue(try InventoryEditing.items(SNBT.decode(text)).isEmpty)
        }
    }

    func testExplicitCancellationKeepsSlotInputAndAllowsASecondCopy() async throws {
        var text = try inventory()
        let editor = InventorySlotSession(worker: WorkPool(name: "Held item copy", count: 1))
        editor.choose(0, entries: try entries(text))
        let started = expectation(description: "Item copy baseline held")
        let resumed = expectation(description: "Old item copy baseline resumed")
        let gate = InventoryCopyGate()
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3700,
            baseline: {
                started.fulfill()
                await gate.wait()
                resumed.fulfill()
                return nil
            }, current: { text },
            accept: { _ in
                XCTFail("Cancelled copy was delivered")
                return false
            })
        await fulfillment(of: [started], timeout: 5)
        editor.countText = "9"
        let input = editor.input
        editor.cancel()
        XCTAssertFalse(editor.busy)
        XCTAssertEqual(editor.input, input)
        XCTAssertTrue(editor.message.contains("cancelled"))
        XCTAssertFalse(editor.message.contains("Preparing"))
        editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "", current: { text }, accept: { text = $0 })
        await editor.waitUntilIdle()
        XCTAssertEqual(try entries(text)[0]?["Count"], .byte(9))
        var copied = false
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3700, current: { text },
            accept: { _ in
                copied = true
                return true
            })
        await editor.waitUntilIdle()
        XCTAssertTrue(copied, editor.message)
        await gate.release()
        await fulfillment(of: [resumed], timeout: 5)
        XCTAssertTrue(editor.message.contains("opened"))
    }

    func testCancelledItemCopyClearsTheProgressMessageAndAllowsRetry() async throws {
        let text = try inventory()
        let editor = InventorySlotSession(worker: WorkPool(name: "Cancelled item copy", count: 1))
        editor.choose(0, entries: try entries(text))
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3700, baseline: { throw CancellationError() }, current: { text },
            accept: { _ in
                XCTFail("Cancelled copy was delivered")
                return false
            })
        await editor.waitUntilIdle()
        XCTAssertFalse(editor.busy)
        XCTAssertTrue(editor.message.contains("cancelled"))
        var copied: InventoryItemCopy?
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3700, current: { text },
            accept: {
                copied = $0
                return true
            })
        await editor.waitUntilIdle()
        XCTAssertFalse(editor.busy)
        XCTAssertNotNil(copied, editor.message)
        XCTAssertTrue(editor.message.contains("opened"))
    }

    func testNewInputCanRetryAfterEmptyOrCanonicalItemAcceptance() async throws {
        for clearing in [false, true] {
            var text = try inventory()
            let worker = WorkPool(name: "Canonical inventory baseline", count: 1)
            let editor = InventorySlotSession(worker: worker)
            editor.choose(0, entries: try entries(text))
            if !clearing { editor.item = "emerald" }
            editor.countText = "1"
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            let started = expectation(description: "Baseline writer held")
            let holding = Task {
                try await worker.run {
                    started.fulfill()
                    gate.wait()
                }
            }
            await fulfillment(of: [started], timeout: 5)
            editor.update(
                clearing ? 0 : 1, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
                accept: { text = $0 })
            editor.countText = "9"
            gate.signal()
            try await holding.value
            await editor.waitUntilIdle()
            if clearing { XCTAssertNil(try entries(text)[0]) } else { XCTAssertEqual(try entries(text)[0]?["id"], .string("minecraft:emerald")) }
            XCTAssertEqual(editor.countText, "9")
            XCTAssertTrue(editor.hasInputChanges)
            editor.acceptInput(
                source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertEqual(try entries(text)[0]?["Count"], .byte(9))
            XCTAssertEqual(try entries(text)[0]?["id"], .string(clearing ? "minecraft:diamond" : "minecraft:emerald"))
            XCTAssertFalse(editor.hasInputChanges)
        }
    }

    func testRepeatedInputDuringSlotAcceptanceKeepsTheCurrentSelection() async throws {
        var text = try inventory()
        let worker = WorkPool(name: "Repeated inventory input", count: 1)
        let editor = InventorySlotSession(worker: worker)
        let values = try entries(text)
        editor.choose(0, entries: values)
        editor.countText = "1"
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Repeated input writer held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.select(
            1, entries: values, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
            accept: { text = $0 })
        editor.countText = "9"
        editor.countText = "1"
        gate.signal()
        try await holding.value
        await editor.waitUntilIdle()
        XCTAssertEqual(editor.selected, 0)
        XCTAssertEqual(editor.countText, "1")
        XCTAssertEqual(try entries(text)[0]?["Count"], .byte(1))
        XCTAssertEqual(try entries(text)[0]?["Custom"], values[0]?["Custom"])
    }

    func testSlotNumberSelectionAcceptsCurrentInputAndEditsBoundarySlots() async throws {
        for slot in [-128, 127] {
            var text = try inventory()
            let editor = InventorySlotSession(worker: WorkPool(name: "Numbered inventory slot", count: 1))
            let original = try entries(text)
            editor.choose(0, entries: original)
            editor.countText = "3"
            editor.select(
                slot, entries: original, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
                accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertEqual(editor.selected, slot)
            XCTAssertEqual(try entries(text)[0]?["Count"], .byte(3))
            XCTAssertEqual(try entries(text)[0]?["Custom"], original[0]?["Custom"])
            editor.item = "emerald"
            editor.countText = "2"
            editor.reconcile(entries: try entries(text))
            XCTAssertEqual(editor.selected, slot)
            XCTAssertEqual(editor.countText, "2")
            XCTAssertTrue(editor.hasInputChanges)
            editor.acceptInput(
                source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            let updated = try entries(text)
            XCTAssertEqual(updated[slot]?["Slot"], .byte(Int8(slot)))
            XCTAssertEqual(updated[slot]?["id"], .string("minecraft:emerald"))
            XCTAssertEqual(updated[slot]?["Count"], .byte(2))
            XCTAssertEqual(updated[1], original[1])
            XCTAssertFalse(editor.hasInputChanges)
            editor.update(0, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
            await editor.waitUntilIdle()
            editor.reconcile(entries: try entries(text))
            XCTAssertNil(try entries(text)[slot])
            XCTAssertEqual(editor.selected, slot)
        }
    }

    func testInvalidSlotNumberKeepsSelectionAndPendingInput() async throws {
        var text = try inventory()
        let original = text
        let editor = InventorySlotSession(worker: WorkPool(name: "Invalid inventory number", count: 1))
        let values = try entries(text)
        editor.choose(0, entries: values)
        editor.item = "emerald"
        editor.countText = "3"
        let input = editor.input
        for slot in [nil, -129, 128, Int.max] as [Int?] {
            editor.select(
                slot, entries: values, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
                accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertEqual(text, original)
            XCTAssertEqual(editor.input, input)
            XCTAssertTrue(editor.hasInputChanges)
            XCTAssertTrue(editor.message.contains("Slot"))
            XCTAssertFalse(editor.busy)
        }
        editor.countText = "4"
        XCTAssertTrue(editor.message.isEmpty)
    }

    func testRejectedDraftDeliveryKeepsInputAndOriginalBaselineForRetry() async throws {
        var text = try inventory()
        let original = text
        let editor = InventorySlotSession(worker: WorkPool(name: "Rejected inventory delivery", count: 1))
        let values = try entries(text)
        editor.choose(0, entries: values)
        editor.item = "emerald"
        editor.countText = "3"
        let input = editor.input
        editor.select(
            1, entries: values, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { _ in })
        await editor.waitUntilIdle()
        XCTAssertEqual(text, original)
        XCTAssertEqual(editor.input, input)
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("no longer active"))
        editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
        await editor.waitUntilIdle()
        let updated = try entries(text)
        XCTAssertEqual(updated[0]?["id"], .string("minecraft:emerald"))
        XCTAssertEqual(updated[0]?["Count"], .byte(3))
        XCTAssertEqual(updated[0]?["Custom"], values[0]?["Custom"])
        XCTAssertFalse(editor.hasInputChanges)
    }

    func testAcceptedInputShowsCanonicalValuesAndNoLongerBlocksCopying() async throws {
        var text = try inventory()
        let editor = InventorySlotSession(worker: WorkPool(name: "Canonical slot input", count: 1))
        editor.choose(0, entries: try entries(text))
        editor.item = "diamond"
        editor.countText = " 1 "
        editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
        await editor.waitUntilIdle()
        XCTAssertEqual(editor.item, "minecraft:diamond")
        XCTAssertEqual(editor.countText, "1")
        XCTAssertFalse(editor.hasInputChanges)
        XCTAssertEqual(try entries(text)[0]?["Count"], .byte(1))
    }

    func testSelectingNextSlotAcceptsTypedCountAndKeepsItemMetadata() async throws {
        var text = try inventory()
        let editor = InventorySlotSession(worker: WorkPool(name: "Slot selection test", count: 1))
        let values = try entries(text)
        editor.choose(0, entries: values)
        editor.countText = "1"
        editor.select(
            1, entries: values, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
            accept: { text = $0 })
        await editor.waitUntilIdle()
        XCTAssertEqual(editor.selected, 1)
        XCTAssertEqual(editor.count, 2)
        XCTAssertFalse(editor.hasInputChanges)
        let updated = try entries(text)
        XCTAssertEqual(updated[0]?["Count"], .byte(1))
        XCTAssertEqual(updated[0]?["Custom"], values[0]?["Custom"])
        XCTAssertEqual(updated[1], values[1])
    }

    func testInvalidSlotInputKeepsOriginalSelectionAndText() async throws {
        var text = try inventory()
        let original = text
        let editor = InventorySlotSession(worker: WorkPool(name: "Invalid slot input test", count: 1))
        let values = try entries(text)
        for input in ["oops", "128"] {
            editor.choose(0, entries: values)
            editor.countText = input
            editor.select(
                1, entries: values, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
                accept: { text = $0 })
            await editor.waitUntilIdle()
            XCTAssertEqual(editor.selected, 0)
            XCTAssertEqual(editor.countText, input)
            XCTAssertEqual(text, original)
            XCTAssertFalse(editor.message.isEmpty)
        }
    }

    func testSlotTransitionDoesNotEraseInputTypedDuringAcceptance() async throws {
        var text = try inventory()
        let worker = WorkPool(name: "Slot transition race", count: 1)
        let editor = InventorySlotSession(worker: worker)
        let values = try entries(text)
        editor.choose(0, entries: values)
        editor.countText = "1"
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Slot transition held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.select(
            1, entries: values, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
            accept: { text = $0 })
        editor.countText = "9"
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        XCTAssertEqual(try entries(text)[0]?["Count"], .byte(1))
        XCTAssertEqual(editor.selected, 0)
        XCTAssertEqual(editor.countText, "9")
        XCTAssertTrue(editor.hasInputChanges)
    }

    private func inventory() throws -> String {
        try SNBT.encode(
            .compound([
                "Items": .list(
                    type: 10,
                    [
                        .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "Count": .byte(64), "Custom": .long(9_007_199_254_740_993)]),
                        .compound(["Slot": .byte(1), "id": .string("minecraft:stone"), "Count": .byte(2)]),
                    ])
            ]))
    }

    private func entries(_ text: String) throws -> [Int: NBT] {
        Dictionary(uniqueKeysWithValues: try InventoryEditing.items(SNBT.decode(text)).map { ($0["Slot"]!.integer!, $0) })
    }

    func testAcceptedSlotWriteSurvivesSelectingAndEditingTheNextSlot() async throws {
        var text = try inventory()
        let worker = WorkPool(name: "Inventory write test", count: 1)
        let editor = InventorySlotSession(worker: worker)
        let values = try entries(text)
        editor.choose(0, entries: values)
        editor.count = 1
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Slot writer held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.update(1, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
        editor.choose(1, entries: values)
        editor.item = "minecraft:gold_ingot"
        editor.count = 7
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        let updated = try entries(text)
        XCTAssertEqual(updated[0]?["Count"], .byte(1))
        XCTAssertEqual(updated[0]?["Custom"], .long(9_007_199_254_740_993))
        XCTAssertEqual(updated[1], values[1])
        editor.reconcile(entries: updated)
        XCTAssertEqual(editor.selected, 1)
        XCTAssertEqual(editor.item, "minecraft:gold_ingot")
        XCTAssertEqual(editor.count, 7)
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertFalse(editor.busy)
        XCTAssertTrue(editor.message.contains("Slot 0 updated"))
    }

    func testAcceptedWritePreservesNewerInputForTheSameSlot() async throws {
        var text = try inventory()
        let worker = WorkPool(name: "New slot input test", count: 1)
        let editor = InventorySlotSession(worker: worker)
        editor.choose(0, entries: try entries(text))
        editor.count = 1
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Slot write held for newer input")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.update(1, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
        editor.count = 64
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        let updated = try entries(text)
        XCTAssertEqual(updated[0]?["Count"], .byte(1))
        editor.reconcile(entries: updated)
        XCTAssertEqual(editor.count, 64)
        XCTAssertTrue(editor.hasInputChanges)
    }

    func testLateSlotWriteRejectsNewerRawNBTWithAnActionableMessage() async throws {
        var text = try inventory()
        let worker = WorkPool(name: "Raw slot conflict test", count: 1)
        let editor = InventorySlotSession(worker: worker)
        editor.choose(0, entries: try entries(text))
        editor.count = 1
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Raw NBT conflict held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.update(1, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
        text = try SNBT.encode(InventoryEditing.update(SNBT.decode(text), slot: 1, item: "minecraft:emerald", count: 12, dataVersion: 3700))
        let changed = text
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        XCTAssertEqual(text, changed)
        XCTAssertTrue(editor.message.contains("Set slot again"))
        XCTAssertEqual(editor.count, 1)
        XCTAssertTrue(editor.hasInputChanges)
    }

    func testClosingOrChangingAnInventoryCancelsItsPendingWrite() async throws {
        var text = try inventory()
        let original = text
        let worker = WorkPool(name: "Cancelled inventory test", count: 1)
        let editor = InventorySlotSession(worker: worker)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Cancelled writer held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        editor.update(0, source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text }, accept: { text = $0 })
        editor.cancel()
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        XCTAssertEqual(text, original)
        XCTAssertFalse(editor.busy)
        XCTAssertTrue(editor.message.contains("cancelled"))
        XCTAssertTrue(editor.message.contains("input is kept"))
    }

    func testEmptySlotAndNestedInventoryPreserveOtherOwnersAndFields() async throws {
        let child = try SNBT.decode(inventory())
        var text = try SNBT.encode(.compound(["Owners": .list(type: 10, [child, child]), "Unknown": .longs([9_007_199_254_740_993])]))
        let worker = WorkPool(name: "Nested slot test", count: 1)
        let editor = InventorySlotSession(worker: worker)
        editor.reconcile(entries: try entries(inventory()), owner: try InventoryOwner(root: SNBT.decode(text), path: [.key("Owners"), .index(1)]))
        editor.choose(0, entries: try entries(inventory()))
        editor.update(
            0, source: text, key: "Items", path: [.key("Owners"), .index(1)], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
            accept: { text = $0 })
        await editor.waitUntilIdle()
        let updated = try SNBT.decode(text)
        XCTAssertEqual(updated["Owners"]?.items.first, child)
        XCTAssertEqual(updated["Owners"]?.items.last?["Items"]?.items.count, 1)
        XCTAssertEqual(updated["Unknown"], .longs([9_007_199_254_740_993]))
        editor.reconcile(entries: try entries(SNBT.encode(updated["Owners"]!.items.last!)))
        XCTAssertEqual(editor.count, 1)
        XCTAssertEqual(editor.item, "")
        XCTAssertFalse(editor.hasInputChanges)
    }

    func testRefreshKeepsTypedInputAndUpdatesUneditedSlotValues() throws {
        let editor = InventorySlotSession(worker: WorkPool(name: "Slot refresh test", count: 1))
        let values = try entries(inventory())
        editor.choose(0, entries: values)
        editor.count = 6
        editor.reconcile(entries: values)
        XCTAssertEqual(editor.count, 6)
        editor.choose(1, entries: values)
        let changed = try entries(
            SNBT.encode(InventoryEditing.update(SNBT.decode(inventory()), slot: 1, item: "minecraft:emerald", count: 3, dataVersion: 3700)))
        editor.reconcile(entries: changed)
        XCTAssertEqual(editor.item, "minecraft:emerald")
        XCTAssertEqual(editor.count, 3)
    }
}

private actor InventoryCopyGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        if released { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
