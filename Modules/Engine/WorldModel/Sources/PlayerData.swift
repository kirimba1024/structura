import Foundation
import Minecraft

package struct PlayerData: Identifiable, Sendable {
    package let id: String
    package let name: String
    package let file: URL
    package let world: URL
    package let nested: Bool
    package let root: NBT
    package let player: NBT
    package let digest: Data
    package let dataVersion: Int
    package var canSave: Bool { JavaWriteSupport.playerVersions.contains(dataVersion) }
    package var position: SIMD3<Double>? {
        guard case .list(type: 6, let nodes)? = player["Pos"], nodes.count == 3,
            nodes.allSatisfy({ if case .double = $0 { true } else { false } })
        else { return nil }
        let values = nodes.compactMap(\.number)
        let point = SIMD3(values[0], values[1], values[2])
        return CoordinateLimits.contains(point) ? point : nil
    }
    package func replacing(_ data: NBT) -> Self {
        Self(id: id, name: name, file: file, world: world, nested: nested, root: root, player: data, digest: digest, dataVersion: dataVersion)
    }

    package var dimension: String { Self.dimension(in: player) }

    package static func dimension(in player: NBT) -> String {
        if let name = player["Dimension"]?.text { return name }
        switch player["Dimension"]?.integer {
        case -1: return "minecraft:the_nether"
        case 1: return "minecraft:the_end"
        default: return "minecraft:overworld"
        }
    }
    package init(id: String, name: String, file: URL, world: URL, nested: Bool, root: NBT, player: NBT, digest: Data, dataVersion: Int) {
        self.id = id
        self.name = name
        self.file = file
        self.world = world
        self.nested = nested
        self.root = root
        self.player = player
        self.digest = digest
        self.dataVersion = dataVersion
    }

}
