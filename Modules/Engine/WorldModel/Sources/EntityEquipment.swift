import Foundation

package enum EntityEquipmentSlot: Int, CaseIterable, Sendable {
    case mainhand, offhand, head, chest, legs, feet
    package var key: String { ["mainhand", "offhand", "head", "chest", "legs", "feet"][rawValue] }
    package var label: String { ["Main hand", "Offhand", "Head", "Chest", "Legs", "Feet"][rawValue] }
}

package enum PlayerEquipmentSlot: Int, CaseIterable, Sendable {
    case head = 103
    case chest = 102
    case legs = 101
    case feet = 100
    case offhand = -106
    package var key: String {
        switch self {
        case .head: "head"
        case .chest: "chest"
        case .legs: "legs"
        case .feet: "feet"
        case .offhand: "offhand"
        }
    }
    package var label: String { key.prefix(1).uppercased() + key.dropFirst() }
}

package enum EntityGearSlot: String, Sendable {
    case mainhand, offhand, head, chest, legs, feet, body, saddle
    package var label: String {
        EntityEquipmentSlot.allCases.first { $0.key == rawValue }?.label ?? (self == .body ? "Body" : "Saddle")
    }
}

package struct EntityEquipment {
    package struct StoredItem {
        package let slot: EntityGearSlot
        package let item: NBT
    }
    package let armor: [NBT]
    package let hands: [NBT]
    package let body: NBT?
    package let saddle: NBT?
    package let hasLegacySaddle: Bool
    package var storedItems: [StoredItem] {
        let items: [(EntityGearSlot, NBT?)] = [
            (.mainhand, hands.first), (.offhand, hands.dropFirst().first),
            (.head, armor.dropFirst(3).first), (.chest, armor.dropFirst(2).first), (.legs, armor.dropFirst().first), (.feet, armor.first), (.body, body),
            (.saddle, saddle),
        ]
        return items.compactMap { slot, item in item.map { StoredItem(slot: slot, item: $0) } }
    }
    package init(_ data: NBT, id: String? = nil) {
        if case .compound(let equipment)? = data["equipment"] {
            body = equipment["body"]
            saddle = equipment["saddle"]
            hasLegacySaddle = false
        } else {
            body = data["body_armor_item"] ?? data["ArmorItem"] ?? data["DecorItem"]
            saddle = data["SaddleItem"]
            hasLegacySaddle = data["Saddle"]?.integer == 1
        }
        if (id ?? data["id"]?.text) == "minecraft:player", let items = data["Inventory"]?.items {
            let equipment = data["equipment"] ?? .compound([:])
            func wornItem(_ slot: PlayerEquipmentSlot) -> NBT {
                items.first { $0["Slot"]?.integer == slot.rawValue } ?? equipment[slot.key] ?? .compound([:])
            }
            armor = [PlayerEquipmentSlot.feet, .legs, .chest, .head].map(wornItem)
            let held = data["SelectedItemSlot"]?.integer.flatMap { slot in
                (0...8).contains(slot) ? items.first { $0["Slot"]?.integer == slot } : nil
            }
            hands = [held ?? equipment["mainhand"] ?? .compound([:]), wornItem(.offhand)]
        } else if case .compound(let equipment)? = data["equipment"] {
            armor = ["feet", "legs", "chest", "head"].map { equipment[$0] ?? .compound([:]) }
            hands = ["mainhand", "offhand"].map { equipment[$0] ?? .compound([:]) }
        } else if let legacy = data["Equipment"]?.items, !legacy.isEmpty {
            hands = Array(legacy.prefix(1))
            armor = Array(legacy.dropFirst().prefix(4))
        } else {
            armor = data["ArmorItems"]?.items ?? data["armor_items"]?.items ?? []
            hands = data["HandItems"]?.items ?? data["hand_items"]?.items ?? []
        }
    }
}
