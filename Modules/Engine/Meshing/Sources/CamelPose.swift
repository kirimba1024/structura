import WorldModel

package enum CamelPose {
    package static func active(_ data: NBT) -> Bool { data["id"]?.text == "minecraft:camel" }
    private static func sitting(_ data: NBT) -> Bool { (data["LastPoseTick"]?.integer ?? 0) < 0 }
    private static func saddled(_ data: NBT) -> Bool {
        guard let item = data["SaddleItem"],item["id"]?.text == "minecraft:saddle" else { return false }
        return (item["count"]?.integer ?? item["Count"]?.integer ?? 1) > 0
    }

    package static func visible(_ name: String,data: NBT) -> Bool {
        guard active(data) else { return true }
        if name == "saddle" || name == "bridle" { return saddled(data) }
        if name == "reins" { return saddled(data) && !(data["Passengers"]?.items.isEmpty ?? true) }
        return true
    }

    package static func transform(_ original: [Float],name: String,data: NBT,inverted: Bool) -> [Float] {
        guard active(data),original.count == 9 else { return original }
        var t = original
        if sitting(data) {
            switch name {
            case "body": t[1] = 23.9
            case "tail": t[3] = 0.87266463
            case "left_front_leg","right_front_leg":
                t[1] = 21.6;t[2] = 1.5;t[3] = -1.5707964;t[4] = name == "left_front_leg" ? -0.17453292 : 0.17453292
            case "left_hind_leg","right_hind_leg":
                t[0] = name == "left_hind_leg" ? 5.9 : -5.9;t[1] = 21.5;t[2] = 14.5;t[3] = -1.5707964;t[4] = name == "left_hind_leg" ? -0.2617994 : 0.2617994
            default: break
            }
        }
        if name == "head" {
            let pitch = (data["Rotation"]?.items.dropFirst().first?.number ?? 0) * (inverted ? -1 : 1)
            if pitch.isFinite { t[3] = Float(max(-25,min(45,pitch))) * 0.017453292 }
        }
        return t
    }
}
