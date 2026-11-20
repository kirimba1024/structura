import WorldModel

enum RidingPose {
    static func affects(_ data: NBT) -> Bool {
        guard let id = data["id"]?.text, id.hasPrefix("minecraft:") else { return false }
        let kind = String(id.dropFirst(10))
        return EntityWalkMotion.humanoids.contains(kind) && !["villager", "wandering_trader", "witch"].contains(kind)
    }

    static func wrapped(_ value: Float) -> Float {
        var result = value.truncatingRemainder(dividingBy: 360)
        if result >= 180 { result -= 360 }
        if result < -180 { result += 360 }
        return result
    }

    static func bodyYaw(_ entity: WorldEntity, livingVehicle: Bool) -> Float {
        guard livingVehicle, let vehicle = entity.vehicle else { return entity.id == "minecraft:shulker" ? 0 : entity.yaw }
        return bodyYaw(entity.yaw, vehicleYaw: vehicle.yaw)
    }

    static func bodyYaw(_ yaw: Float, vehicleYaw: Float) -> Float {
        let difference = min(85, max(-85, wrapped(yaw - vehicleYaw)))
        return yaw - difference + (difference * difference > 2500 ? difference * 0.2 : 0)
    }

    static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        guard affects(data) else { return original }
        var result = original
        let left = name.hasPrefix("left_")
        if name.hasSuffix("_leg") || name.hasSuffix("_pants") {
            result[3] = -1.4137167
            result[4] = left ? -.pi / 10 : .pi / 10
            result[5] = left ? -.pi / 40 : .pi / 40
        } else if name.hasSuffix("_arm") || name.hasSuffix("_sleeve") {
            result[3] -= .pi / 5
        }
        return result
    }
}
