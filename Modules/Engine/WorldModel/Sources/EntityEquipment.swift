import Foundation

package enum EntityEquipmentSlot: Int,CaseIterable,Sendable {
    case mainhand,offhand,head,chest,legs,feet
    package var key: String { ["mainhand","offhand","head","chest","legs","feet"][rawValue] }
    package var label: String { ["Main hand","Offhand","Head","Chest","Legs","Feet"][rawValue] }
    package var shortLabel: String { ["Main","Offhand","Head","Chest","Legs","Feet"][rawValue] }
}

package enum PlayerEquipmentSlot: Int,CaseIterable,Sendable {
    case head = 103,chest = 102,legs = 101,feet = 100,offhand = -106
    package var key: String {
        switch self {
        case .head: "head"
        case .chest: "chest"
        case .legs: "legs"
        case .feet: "feet"
        case .offhand: "offhand"
        }
    }
    package var label: String { key.prefix(1).uppercased()+key.dropFirst() }
}

package struct EntityEquipment {
    package let armor: [NBT]
    package let hands: [NBT]
    package init(_ data: NBT) {
        if data["id"]?.text == "minecraft:player",let items = data["Inventory"]?.items {
            let equipment = data["equipment"] ?? .compound([:])
            func wornItem(_ slot: PlayerEquipmentSlot) -> NBT {
                items.first { $0["Slot"]?.integer == slot.rawValue } ?? equipment[slot.key] ?? .compound([:])
            }
            armor = [PlayerEquipmentSlot.feet,.legs,.chest,.head].map(wornItem)
            let selected = data["SelectedItemSlot"]?.integer ?? 0
            let hotbar = (0...8).contains(selected) ? selected : 0
            hands = [items.first { $0["Slot"]?.integer == hotbar } ?? .compound([:]),wornItem(.offhand)]
        } else if case .compound(let equipment)? = data["equipment"] {
            armor = ["feet","legs","chest","head"].map { equipment[$0] ?? .compound([:]) }
            hands = ["mainhand","offhand"].map { equipment[$0] ?? .compound([:]) }
        } else if let legacy = data["Equipment"]?.items,!legacy.isEmpty {
            hands = Array(legacy.prefix(1)); armor = Array(legacy.dropFirst().prefix(4))
        } else {
            armor = data["ArmorItems"]?.items ?? data["armor_items"]?.items ?? []
            hands = data["HandItems"]?.items ?? data["hand_items"]?.items ?? []
        }
    }
}
