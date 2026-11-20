import WorldModel

package struct NativeDeathRootProfile: Decodable, Sendable {
    package let kind: String
    package let renderer: String
    package let named: Bool
    package let sleeping: Bool
    package let sleepingPose: Bool
    package let rider: Bool
    package let baby: Bool
    package let sitting: Bool
    package let face: Int
    package let pitch: Float
    package let vehicleYaw: Float

    package func fields(yaw: Float = 137, ticks: Int = 10) -> [String: NBT] {
        var result: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "DeathTime": .short(Int16(ticks)), "Age": .int(baby ? -100 : 0),
            "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ]
        if named { result["CustomName"] = .string("Dinnerbone") }
        if sleeping {
            result["SleepingX"] = .int(0)
            result["SleepingY"] = .int(0)
            result["SleepingZ"] = .int(0)
        }
        if kind == "camel" { result["LastPoseTick"] = .long(sitting ? -1234 : 1234) }
        if kind == "shulker" {
            result["AttachFace"] = .byte(Int8(face))
            result["Peek"] = .byte(65)
        }
        return result
    }

    package func entity(yaw: Float = 137, ticks: Int = 10) -> WorldEntity {
        WorldEntity(
            id: "minecraft:" + kind, position: .zero, yaw: yaw, data: .compound(fields(yaw: yaw, ticks: ticks)),
            vehicle: rider ? .init(id: "minecraft:horse", yaw: vehicleYaw) : nil)
    }

    package var focused: Bool { ["cow", "spider", "enderman", "camel", "shulker", "pufferfish", "phantom", "wolf"].contains(kind) }
    package var gallery: Bool { focused && !sleepingPose }
}
