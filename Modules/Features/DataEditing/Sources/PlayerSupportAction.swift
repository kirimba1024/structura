import Document
import Foundation
import WorldModel

package enum PlayerSupportAction: Sendable {
    case move(PlayerDestination)
    case restoreInventory(URL, enderChest: Bool)

    package var title: String {
        switch self {
        case .move: "Move player"
        case .restoreInventory(_, let ender): ender ? "Restore Ender chest" : "Restore player inventory"
        }
    }
}

package struct PlayerChange: Sendable {
    package let player: PlayerData
    package let before: String
    package let after: String
    package let beforeValue: NBT
    package let acceptedForSave: Bool
    package var hasChanges: Bool { !before.utf8.elementsEqual(after.utf8) || beforeValue != player.player }

    init(player: PlayerData, before: String, after: String, beforeValue: NBT, acceptedForSave: Bool = false) {
        self.player = player
        self.before = before
        self.after = after
        self.beforeValue = beforeValue
        self.acceptedForSave = acceptedForSave
    }
}
