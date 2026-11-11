import Concurrency
import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@testable import Concurrency
@testable import WorldModel

@MainActor final class InventoryItemCopySessionTests: XCTestCase {
    private let first: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(7), "Custom": .long(99)])
    private let second: NBT = .compound(["Slot": .byte(1), "id": .string("minecraft:stone"), "count": .int(2)])

    func testCopyKeepsTheClickedSlotAfterSelectingTheNextSlot() async throws {
        let text = try SNBT.encode(.compound(["Items": .list(type: 10, [first, second])]))
        let values = [0: first, 1: second]
        let worker = WorkPool(name: "Held item copy", count: 1)
        let editor = InventorySlotSession(worker: worker)
        editor.choose(0, entries: values)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Item copy worker held")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        var result: InventoryItemCopy?
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, current: { text },
            accept: {
                result = $0
                return true
            })
        editor.choose(1, entries: values)
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        let copy = try XCTUnwrap(result)
        XCTAssertEqual(try copy.template.clipboard().entities?.first?["Item"]?["Custom"], .long(99))
        XCTAssertEqual(copy.identifier, "minecraft:diamond")
        XCTAssertEqual(copy.pathText, "Items[0]")
        XCTAssertEqual(editor.selected, 1)
        XCTAssertEqual(editor.item, "minecraft:stone")
        XCTAssertEqual(editor.count, 2)
        XCTAssertFalse(editor.busy)
    }

    func testNewSlotInputStopsAPendingCopyBeforeNavigation() async throws {
        let text = try SNBT.encode(.compound(["Items": .list(type: 10, [first, second])]))
        let worker = WorkPool(name: "New input during copy", count: 1)
        let editor = InventorySlotSession(worker: worker)
        editor.choose(0, entries: [0: first, 1: second])
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Copy held for new input")
        let holding = Task {
            try await worker.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        var accepted = false
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, current: { text },
            accept: { _ in
                accepted = true
                return true
            })
        editor.choose(1, entries: [0: first, 1: second])
        editor.item = "minecraft:emerald"
        editor.count = 12
        gate.signal()
        _ = try await holding.value
        await editor.waitUntilIdle()
        XCTAssertFalse(accepted)
        XCTAssertTrue(editor.message.contains("New slot input"))
        XCTAssertEqual(editor.selected, 1)
        XCTAssertEqual(editor.item, "minecraft:emerald")
        XCTAssertEqual(editor.count, 12)
    }

    func testNewerRawNBTAndCancelRejectPendingCopies() async throws {
        let original = try SNBT.encode(.compound(["Items": .list(type: 10, [first])]))
        let worker = WorkPool(name: "Rejected item copies", count: 1)
        let editor = InventorySlotSession(worker: worker)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        for cancelling in [false, true] {
            var text = original
            var accepted = false
            editor.choose(0, entries: [0: first])
            let started = expectation(description: "Rejected item copy held")
            let holding = Task {
                try await worker.run {
                    started.fulfill()
                    gate.wait()
                    return true
                }
            }
            await fulfillment(of: [started], timeout: 5)
            editor.copyItem(
                source: text, key: "Items", path: [], dataVersion: 3955, current: { text },
                accept: { _ in
                    accepted = true
                    return true
                })
            if cancelling {
                editor.cancel()
            } else {
                text = try SNBT.encode(InventoryEditing.update(SNBT.decode(text), slot: 0, item: "minecraft:diamond", count: 9, dataVersion: 3955))
            }
            let current = text
            gate.signal()
            _ = try await holding.value
            await editor.waitUntilIdle()
            XCTAssertFalse(accepted)
            XCTAssertEqual(text, current)
            XCTAssertFalse(editor.busy)
            if !cancelling { XCTAssertTrue(editor.message.contains("Edit item copy again")) }
        }
    }

    func testCopyRequiresAcceptingNewInputAndReportsAnInactiveDestination() async throws {
        let text = try SNBT.encode(.compound(["Items": .list(type: 10, [first])]))
        let editor = InventorySlotSession(worker: WorkPool(name: "Item copy acceptance", count: 1))
        editor.choose(0, entries: [0: first])
        editor.count = 1
        var accepted = false
        editor.copyItem(
            source: text, key: "Items", path: [], dataVersion: 3955, current: { text },
            accept: { _ in
                accepted = true
                return true
            })
        await editor.waitUntilIdle()
        XCTAssertFalse(accepted)
        XCTAssertTrue(editor.message.contains("Accept the new item ID or Quantity"))
        XCTAssertEqual(editor.count, 1)
        editor.choose(0, entries: [0: first])
        editor.copyItem(source: text, key: "Items", path: [], dataVersion: 3955, current: { text }, accept: { _ in false })
        await editor.waitUntilIdle()
        XCTAssertTrue(editor.message.contains("no longer active"))
        XCTAssertFalse(editor.busy)
    }
}
