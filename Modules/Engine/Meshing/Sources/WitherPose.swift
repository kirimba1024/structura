import WorldModel

enum WitherPose {
    static func limitation(_ data: NBT) -> String? {
        data["id"]?.text == "minecraft:wither" ? "Wither side-head rotations are not saved; initial angles are shown." : nil
    }

    static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        guard data["id"]?.text == "minecraft:wither", ["left_head", "right_head"].contains(name),
            let yaw = data["Rotation"]?.items.first?.number, yaw.isFinite
        else { return original }
        var result = original
        result[3] = 0
        result[4] = -Float(yaw) * 0.017453292
        return result
    }
}
