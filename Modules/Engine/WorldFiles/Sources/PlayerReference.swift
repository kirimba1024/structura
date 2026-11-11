import Foundation
import WorldModel

package struct PlayerReference: Identifiable, Sendable {
    package let id: String
    package let file: URL
    package let world: URL
    package let nested: Bool
    package let cachedName: String?
    package let localID: String?
    package var name: String { cachedName ?? (nested || id == localID ? "Local player" : id) }

    package init(id: String, file: URL, world: URL, nested: Bool, cachedName: String? = nil, localID: String? = nil) {
        self.id = id
        self.file = file
        self.world = world
        self.nested = nested
        self.cachedName = cachedName
        self.localID = localID
    }

    package init(_ player: PlayerData) {
        self.init(id: player.id, file: player.file, world: player.world, nested: player.nested, cachedName: player.name)
    }
}
