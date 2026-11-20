import Assets
import Formats
import Minecraft
import WorldModel

enum HumanoidPose {
    static func hasItem(_ item: NBT?) -> Bool {
        guard let item, let id = item["id"]?.text, id != "minecraft:air" else { return false }
        return (ItemStackSchema.countTag(in: item)?.integer ?? 1) > 0
    }

    static func itemArm(_ data: NBT, left: Bool) -> Bool {
        let id = data["id"]?.text ?? ""
        if id.hasPrefix("minecraft:"), id != "minecraft:player", !EntityModelParts.isIllager(data), EntityWalkMotion.humanoids.contains(id.minecraftPath) {
            return false
        }
        let hands = EntityEquipment(data).hands
        let slot = left == (data["LeftHanded"]?.integer != 1) ? 1 : 0
        return hands.indices.contains(slot) && hasItem(hands[slot])
    }

    static func admiring(_ data: NBT) -> Bool {
        guard data["id"]?.text == "minecraft:piglin", let item = EntityEquipment(data).hands.dropFirst().first,
            hasItem(item), let id = item["id"]?.text, case .success(let traits) = EntityPoseTraits.java1211
        else { return false }
        return traits.piglinLoved.contains(id)
    }

    static func admiringArm(_ name: String, data: NBT) -> Bool {
        admiring(data) && (name.hasSuffix("_arm") || name.hasSuffix("_sleeve")) && name.hasPrefix("left_") == (data["LeftHanded"]?.integer != 1)
    }

    static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        guard admiring(data) else { return original }
        var result = original
        if name == "head" {
            result[3] = 0.5
            result[4] = 0
        } else if admiringArm(name, data: data) {
            result[3] = -0.9
            result[4] = name.hasPrefix("left_") ? 0.5 : -0.5
        }
        return result
    }

    static func limitation(_ data: NBT) -> String? {
        for item in EntityEquipment(data).hands.prefix(2) where hasItem(item) {
            if let count = ItemStackSchema.countTag(in: item), count.integer == nil {
                return "Hand item count is invalid. The preview assumes a held item; saved data is preserved."
            }
        }
        return nil
    }
}
