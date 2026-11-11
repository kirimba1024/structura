import Assets
import Foundation
import Minecraft
import WorldModel

package enum WolfPose {
    package static func active(_ data: NBT) -> Bool {
        data["id"]?.text == "minecraft:wolf" && (data["Sitting"]?.integer == 1 || tail(data).angle != nil)
    }

    package static func limitation(_ data: NBT) -> String? {
        tail(data).unavailable ? "Wolf tail pose is unavailable for the saved max-health attributes. The saved data is preserved." : nil
    }

    package static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        guard data["id"]?.text == "minecraft:wolf", original.count == 9 else { return original }
        var t = original
        if data["Sitting"]?.integer == 1 {
            switch name {
            case "upper_body":
                t[0] = -1
                t[1] = 16
                t[2] = -3
                t[3] = 1.2566371
                t[4] = 0
            case "body":
                t[0] = 0
                t[1] = 18
                t[2] = 0
                t[3] = 0.7853982
            case "tail":
                t[0] = -1
                t[1] = 21
                t[2] = 6
            case "right_hind_leg":
                t[0] = -2.5
                t[1] = 22.7
                t[2] = 2
                t[3] = 4.712389
            case "left_hind_leg":
                t[0] = 0.5
                t[1] = 22.7
                t[2] = 2
                t[3] = 4.712389
            case "right_front_leg":
                t[0] = -2.49
                t[1] = 17
                t[2] = -4
                t[3] = 5.811947
            case "left_front_leg":
                t[0] = 0.51
                t[1] = 17
                t[2] = -4
                t[3] = 5.811947
            default: break
            }
        }
        if name == "tail", let angle = tail(data).angle { t[3] = angle }
        return t
    }

    private static func tail(_ data: NBT) -> (angle: Float?, unavailable: Bool) {
        guard data["id"]?.text == "minecraft:wolf" else { return (nil, false) }
        if let anger = data["AngerTime"]?.integer, anger > 0, anger <= Int(Int32.max) { return (1.5393804, false) }
        let owner: Bool
        if case .ints(let value)? = data["Owner"] { owner = value.count == 4 } else { owner = data["Owner"]?.text.flatMap(UUID.init(uuidString:)) != nil }
        guard owner, data["Health"] != nil else { return (nil, false) }
        let saved = ResourceKnowledge.savedHealth(data)
        guard let health = saved.value else { return (nil, false) }
        guard let maximum = saved.attribute == nil ? 8 : ResourceKnowledge.attributeValue(saved.attribute) else { return (nil, true) }
        let limit = Float(max(1, min(1024, maximum)))
        let value = Float(max(0, min(Double(limit), health)))
        return ((0.55 - ((limit - value) / limit) * 0.4) * Float.pi, false)
    }

}
