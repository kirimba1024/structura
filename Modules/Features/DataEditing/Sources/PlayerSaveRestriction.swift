import Minecraft
import WorldModel

package func playerSaveRestriction(for player: PlayerData?) -> String? {
    guard let player, !player.canSave else { return nil }
    return
        "Draft editing only · This profile uses DataVersion \(player.dataVersion). Player saving supports confirmed Java versions through \(MinecraftTarget.name)."
}
