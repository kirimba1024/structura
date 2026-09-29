import Foundation

struct EntityEquipment {
    let armor: [NBT]
    let hands: [NBT]
    init(_ data: NBT) {
        if case .compound(let equipment)? = data["equipment"] {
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
