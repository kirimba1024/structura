import Concurrency
import DataEditing
import Document
import Formats
import WorldModel
import XCTest

@MainActor final class InventoryOwnerAuditTests: XCTestCase {
    func testPendingQuantityDoesNotMoveToAnotherEntityWhenRawNBTIsReordered() async throws {
        let item: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(1)])
        func entity(_ uuid: Int32, x: Double) -> NBT {
            .compound([
                "id": .string("minecraft:chest_minecart"), "UUID": .ints([0, 0, 0, uuid]),
                "Pos": .list(type: 6, [.double(x), .double(0), .double(0.5)]), "Items": .list(type: 10, [item]),
            ])
        }
        let first = entity(1, x: 0.5)
        let second = entity(2, x: 1.5)
        let inputs = InventoryInputSession()
        let path: [NBTPath.Component] = [.key("Entities"), .index(0)]
        let editor = inputs.editor(key: "Items", path: path, dataVersion: 3955)
        editor.reconcile(entries: [0: item], owner: try InventoryOwner(root: .compound(["Entities": .list(type: 10, [first, second])]), path: path))
        editor.countText = "7"
        var text = try SNBT.encode(.compound(["Entities": .list(type: 10, [second, first])]))
        let reordered = text
        do { try await inputs.acceptAll(current: { text }, accept: { text = $0 }) } catch {
            XCTAssertEqual(text, reordered)
            XCTAssertTrue(editor.hasInputChanges)
        }
        let entities = try XCTUnwrap(SNBT.decode(text)["Entities"]?.items)
        let other = try XCTUnwrap(entities.first { $0["UUID"] == .ints([0, 0, 0, 2]) })
        XCTAssertEqual(other["Items"]?.items.first?["count"], .int(1), "Quantity input for UUID 1 changed UUID 2")
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("owner changed"))
    }

    private let item: NBT = .compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(1)])
    private let path: [NBTPath.Component] = [.key("Entities"), .index(0)]

    private func entity(_ identity: Int32?, x: Double) -> NBT {
        var fields: [String: NBT] = [
            "id": .string("minecraft:chest_minecart"), "Pos": .list(type: 6, [.double(x), .double(0), .double(0.5)]), "Items": .list(type: 10, [item]),
            "Custom": .long(0),
        ]
        if let identity { fields["UUID"] = .ints([0, 0, 0, identity]) }
        return .compound(fields)
    }

    func testVerifiedOwnerKeepsRawFieldsAndAcceptsConsecutiveQuantities() async throws {
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: path, dataVersion: 3955)
        let root: NBT = .compound(["Entities": .list(type: 10, [entity(1, x: 0.5)])])
        var text = try SNBT.encode(root)
        editor.reconcile(entries: [0: item], owner: try InventoryOwner(root: root, path: path))
        editor.countText = "7"
        text = try SNBT.encode(NBTPath(components: path + [.key("Custom")]).replacing(in: root, with: .long(42)))
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        editor.countText = "9"
        try await inputs.acceptAll(current: { text }, accept: { text = $0 })
        let saved = try XCTUnwrap(SNBT.decode(text)["Entities"]?.items.first)
        XCTAssertEqual(saved["Items"]?.items.first?["count"], .int(9))
        XCTAssertEqual(saved["Custom"], .long(42))
        XCTAssertEqual(saved["UUID"], .ints([0, 0, 0, 1]))
        XCTAssertFalse(editor.hasChanges)
    }

    func testAnonymousAndDuplicateUUIDOwnersRejectReorderedLists() async throws {
        for identity: Int32? in [nil, 1] {
            let first = entity(identity, x: 0.5)
            let second = entity(identity, x: 1.5)
            let original: NBT = .compound(["Entities": .list(type: 10, [first, second])])
            let inputs = InventoryInputSession()
            let editor = inputs.editor(key: "Items", path: path, dataVersion: 3955)
            editor.reconcile(entries: [0: item], owner: try InventoryOwner(root: original, path: path))
            editor.countText = "7"
            var text = try SNBT.encode(.compound(["Entities": .list(type: 10, [second, first])]))
            let before = text
            do {
                try await inputs.acceptAll(current: { text }, accept: { text = $0 })
                XCTFail("A reordered owner accepted pending input")
            } catch { XCTAssertTrue(error.localizedDescription.contains("owner changed")) }
            XCTAssertEqual(text, before)
            XCTAssertEqual(editor.countText, "7")
        }
    }

    func testPassengerQuantityStaysWithItsParentAndItsOwnIdentity() async throws {
        for moveParent in [false, true] {
            let first = entity(3, x: 0.5)
            let second = entity(4, x: 1.5)
            let parent: NBT = .compound(["id": .string("minecraft:boat"), "UUID": .ints([0, 0, 0, 1]), "Passengers": .list(type: 10, [first, second])])
            let other: NBT = .compound(["id": .string("minecraft:boat"), "UUID": .ints([0, 0, 0, 2]), "Passengers": .list(type: 10, [first])])
            let root: NBT = .compound(["Entities": .list(type: 10, [parent, other])])
            let path = path + [.key("Passengers"), .index(0)]
            let inputs = InventoryInputSession()
            let editor = inputs.editor(key: "Items", path: path, dataVersion: 3955)
            editor.reconcile(entries: [0: item], owner: try InventoryOwner(root: root, path: path))
            editor.countText = "7"
            let changed: NBT
            if moveParent {
                changed = .compound(["Entities": .list(type: 10, [other, parent])])
            } else {
                changed = try NBTPath(components: [.key("Entities"), .index(0), .key("Passengers")]).replacing(
                    in: root, with: .list(type: 10, [second, first]))
            }
            var text = try SNBT.encode(changed)
            let before = text
            do {
                try await inputs.acceptAll(current: { text }, accept: { text = $0 })
                XCTFail("Passenger input changed owners")
            } catch {}
            XCTAssertEqual(text, before)
            XCTAssertTrue(editor.hasInputChanges)
        }
    }

    func testDeletingAPrecedingOwnerDoesNotRedirectQuantity() async throws {
        let first = entity(1, x: 0.5)
        let selected = entity(2, x: 1.5)
        let last = entity(3, x: 2.5)
        let root: NBT = .compound(["Entities": .list(type: 10, [first, selected, last])])
        let path: [NBTPath.Component] = [.key("Entities"), .index(1)]
        let inputs = InventoryInputSession()
        let editor = inputs.editor(key: "Items", path: path, dataVersion: 3955)
        editor.reconcile(entries: [0: item], owner: try InventoryOwner(root: root, path: path))
        editor.countText = "7"
        var text = try SNBT.encode(.compound(["Entities": .list(type: 10, [selected, last])]))
        let before = text
        do {
            try await inputs.acceptAll(current: { text }, accept: { text = $0 })
            XCTFail("Input followed an index after deletion")
        } catch {}
        XCTAssertEqual(text, before)
        XCTAssertTrue(editor.hasInputChanges)
    }

    func testItemCopyKeepsPendingQuantityWhenTheOwnerChanged() async throws {
        let first = entity(1, x: 0.5)
        let second = entity(2, x: 1.5)
        let root: NBT = .compound(["Entities": .list(type: 10, [first, second])])
        let editor = InventorySlotSession(worker: InventoryInputSession.worker)
        editor.reconcile(entries: [0: item], owner: try InventoryOwner(root: root, path: path))
        editor.countText = "7"
        var text = try SNBT.encode(.compound(["Entities": .list(type: 10, [second, first])]))
        let before = text
        var copied = false
        editor.copyItem(source: text, key: "Items", path: path, dataVersion: 3955, current: { text }, updateSource: { text = $0 }) { _ in
            copied = true
            return true
        }
        await editor.waitUntilIdle()
        XCTAssertFalse(copied)
        XCTAssertEqual(text, before)
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("owner changed"))
    }
}
