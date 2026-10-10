import Foundation

struct PlayerData: Identifiable, Sendable {
    let id: String
    let name: String
    let file: URL
    let world: URL
    let nested: Bool
    let root: NBT
    let player: NBT
    let digest: Data
    let dataVersion: Int
    var canSave: Bool { JavaWriteSupport.playerVersions.contains(dataVersion) }
    var position: SIMD3<Double>? {
        let values = player["Pos"]?.items.compactMap(\.number) ?? []
        guard values.count == 3,values.allSatisfy(\.isFinite),abs(values[0]) <= 30_000_000,abs(values[2]) <= 30_000_000,values[1] >= -2048,values[1] < 2048 else { return nil }
        return SIMD3(values[0],values[1],values[2])
    }
    func replacing(_ data: NBT) -> Self {
        Self(id: id,name: name,file: file,world: world,nested: nested,root: root,player: data,digest: digest,dataVersion: dataVersion)
    }

    var dimension: String {
        if let name = player["Dimension"]?.text { return name }
        switch player["Dimension"]?.integer {
        case -1: return "minecraft:the_nether"
        case 1: return "minecraft:the_end"
        default: return "minecraft:overworld"
        }
    }

}
