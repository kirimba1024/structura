import WorldModel

package enum BreezePose {
    package static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        guard data["id"]?.text == "minecraft:breeze" else { return original }
        var t = original
        switch name {
        case "head": t[1] = 4.25
        case "wind_top":
            t[0] = 0.6
            t[2] = 0
        case "wind_mid":
            t[0] = 0
            t[2] = 0.8
        case "wind_bottom":
            t[0] = -0.25
            t[2] = 0
        case "rods": t[4] = 0
        default: break
        }
        return t
    }
}
