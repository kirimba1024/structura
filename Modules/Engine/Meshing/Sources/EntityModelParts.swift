import Voxel
import Minecraft
import WorldModel
import Foundation

package enum EntityModelParts {
    package static func isHorse(_ data: NBT) -> Bool {
        ["horse","donkey","mule","skeleton_horse","zombie_horse"].contains(data["id"]?.text?.minecraftPath ?? "")
    }

    package static func visible(_ name: String,data: NBT) -> Bool {
        guard isHorse(data) else { return true }
        let baby = (data["Age"]?.number ?? 0) < 0 || data["IsBaby"]?.integer == 1
        if name.hasSuffix("_baby_leg") { return baby }
        if name.hasSuffix("_leg") { return !baby }
        if name == "left_chest" || name == "right_chest" { return data["ChestedHorse"]?.integer == 1 }
        if name.contains("saddle") {
            let saddled = data["Saddle"]?.integer == 1 || data["SaddleItem"]?["id"]?.text == "minecraft:saddle"
            return saddled && (!name.hasSuffix("_line") || !(data["Passengers"]?.items.isEmpty ?? true))
        }
        return true
    }
}
