import AppKit
import DataEditing
import DataUI
import Formats
import SwiftUI
import WorldModel
import XCTest

@MainActor final class PackAnimalInventoryWorkflowTests: XCTestCase {
    func testMountedGridSelectsTheFirstRealCargoSlotForItsStoredVersion() async throws {
        for version in [3700, 3837, 3955] {
            let text = try SNBT.encode(
                .compound([
                    "id": .string("minecraft:llama"), "UUID": .ints([0, 0, 0, 42]), "ChestedHorse": .byte(1), "Strength": .int(1),
                    "Items": .list(type: 10, []),
                ]))
            let input = InventoryInputSession()
            let editor = input.editor(key: "Items", path: [], dataVersion: version, gameVersion: 3955)
            editor.choose(-1, entries: [:])
            let host = NSHostingView(
                rootView: AnyView(InventoryGridPanel(text: .constant(text), dataVersion: version, gameVersion: 3955, input: input)))
            defer { host.rootView = AnyView(EmptyView()) }
            host.frame = NSRect(x: 0, y: 0, width: 550, height: 430)
            let expected = version == 3700 ? 2 : 0
            await waitForLayout(host, when: { editor.selected == expected })
            XCTAssertEqual(editor.selected, expected)
            XCTAssertFalse(editor.hasInputChanges)
            XCTAssertFalse(editor.input.allowCustomSlot)
            XCTAssertEqual(editor.item, "")
        }
    }
}
