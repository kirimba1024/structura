import Voxel
import Meshing
import Minecraft
import WorldModel
import Foundation

extension EditingSession {
    var canSaveToSource: Bool { worldDataVersion.map { JavaWriteSupport.worldVersions.contains($0) } ?? true }
    var canChangeApplyMode: Bool { !retired && !busy && !fileBusy && !brushModel.strokeActive && !placement.reading && !placement.confirming && !blockTransform.isRunning }
    var saveRestriction: String? {
        guard !canSaveToSource,let worldDataVersion else { return nil }
        return "Draft editing only · World saving supports Java 1.18–\(MinecraftTarget.name). This world uses DataVersion \(worldDataVersion). Export a selection as a structure to keep your edits."
    }
    func setApplyImmediately(_ value: Bool) {
        guard canChangeApplyMode else { return }
        brushModel.applyImmediately = value
    }
}

func playerSaveRestriction(for player: PlayerData?) -> String? {
    guard let player,!player.canSave else { return nil }
    return "Draft editing only · This profile uses DataVersion \(player.dataVersion). Player saving supports confirmed Java versions through \(MinecraftTarget.name)."
}
