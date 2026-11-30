import Foundation
import Minecraft
import Voxel
import WorldModel

package enum EntityModelParts {
    static let humanoids: Set<String> = [
        "enderman", "zombie", "husk", "drowned", "zombie_villager", "giant", "skeleton", "stray", "bogged", "wither_skeleton",
        "piglin", "piglin_brute", "zombified_piglin", "player", "villager", "wandering_trader", "witch", "evoker", "vindicator", "pillager", "illusioner",
    ]
    package static let horses: Set<String> = ["horse", "donkey", "mule", "skeleton_horse", "zombie_horse"]
    package static func followsHeadPose(_ name: String, data: NBT) -> Bool {
        if name == "hat" { return true }
        switch data["id"]?.text {
        case "minecraft:rabbit": return ["left_ear", "right_ear", "nose"].contains(name)
        case "minecraft:chicken": return ["beak", "red_thing"].contains(name)
        case "minecraft:wither": return name == "center_head"
        default: return false
        }
    }

    package static func isIllager(_ data: NBT) -> Bool {
        ["minecraft:evoker", "minecraft:vindicator", "minecraft:pillager", "minecraft:illusioner"].contains(data["id"]?.text ?? "")
    }

    package static func isZombie(_ data: NBT) -> Bool {
        ["minecraft:zombie", "minecraft:husk", "minecraft:drowned", "minecraft:zombie_villager", "minecraft:giant", "minecraft:zombified_piglin"].contains(
            data["id"]?.text ?? "")
    }

    package static func isSpider(_ data: NBT) -> Bool {
        ["minecraft:spider", "minecraft:cave_spider"].contains(data["id"]?.text ?? "")
    }

    package static func requiresPose(_ data: NBT) -> Bool {
        isHorse(data) || isLlama(data) || isZombie(data) || isIllager(data) || isSpider(data) || data["id"]?.text == "minecraft:armor_stand"
            || ["minecraft:breeze", "minecraft:frog", "minecraft:enderman", "minecraft:wither"].contains(data["id"]?.text ?? "") || SavedAnimalPose.active(data)
            || ArmadilloPose.active(data)
            || EndermanPose.carrying(data) || ShulkerPose.active(data) || NamedEntityPose.active(data) || WolfPose.active(data) || CamelPose.active(data)
            || (data["Rotation"]?.items.dropFirst().first?.number ?? 0) != 0
            || EntityEquipment(data).hands.contains { HumanoidPose.hasItem($0) }
    }
    package static func isHorse(_ data: NBT) -> Bool {
        horses.contains(data["id"]?.text?.minecraftPath ?? "")
    }

    private static func isLlama(_ data: NBT) -> Bool {
        ["minecraft:llama", "minecraft:trader_llama"].contains(data["id"]?.text ?? "")
    }

    package static func visible(_ name: String, data: NBT) -> Bool {
        if data["id"]?.text == "minecraft:frog", name == "croaking_body" { return false }
        guard SavedAnimalPose.visible(name, data: data), ArmadilloPose.visible(name, data: data), CamelPose.visible(name, data: data) else { return false }
        if isIllager(data), ["arms", "left_arm", "right_arm"].contains(name) {
            let holding = EntityEquipment(data).hands.contains { HumanoidPose.hasItem($0) }
            return name == "arms" ? !holding : holding
        }
        if isLlama(data), name == "left_chest" || name == "right_chest" {
            return data["ChestedHorse"]?.integer == 1 && (data["Age"]?.number ?? 0) >= 0 && data["IsBaby"]?.integer != 1
        }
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
