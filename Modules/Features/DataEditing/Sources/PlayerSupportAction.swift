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

package struct PlayerDraftChange: Sendable {
    package let player: PlayerData
    package let before: String
    package let after: String
    package let beforeValue: NBT
}
