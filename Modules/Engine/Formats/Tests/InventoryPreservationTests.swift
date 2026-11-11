import Formats
import WorldModel
import XCTest

final class InventoryPreservationTests: XCTestCase {
    func testReorderedRemovedAndInsertedSlotsKeepTheirOwnEmptyListTypes() throws {
        let helmet: NBT = .compound(["Slot": .byte(103), "components": .compound(["empty": .list(type: 4, [])])])
        let hand: NBT = .compound(["Slot": .byte(3), "components": .compound(["empty": .list(type: 8, [])])])
        let parsedHelmet: NBT = .compound(["Slot": .byte(103), "components": .compound(["empty": .list(type: 0, [])])])
        let parsedHand: NBT = .compound(["Slot": .byte(3), "components": .compound(["empty": .list(type: 0, [])])])
        let inserted: NBT = .compound(["Slot": .byte(5), "components": .compound(["empty": .list(type: 0, [])])])
        for key in ["Items", "Inventory", "EnderItems"] {
            let original: NBT = .compound([key: .list(type: 10, [helmet, hand])])
            for (parsed, expected) in [
                ([parsedHand, parsedHelmet], [hand, helmet]), ([parsedHelmet], [helmet]),
                ([parsedHand, inserted, parsedHelmet], [hand, inserted, helmet]),
            ] {
                let root: NBT = .compound([key: .list(type: 10, parsed)])
                XCTAssertEqual(try root.preservingEmptyListTypes(from: original), .compound([key: .list(type: 10, expected)]), key)
            }
        }
    }
}
