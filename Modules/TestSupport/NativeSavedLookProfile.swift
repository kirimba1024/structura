import WorldModel

package struct NativeSavedLookProfile: Decodable, Sendable {
    package let kind: String
    package let flags: Int
    package let baby: Bool
    package let yaw: Float
    package let pitch: Float
    package let bodyYaw: Float
    package let headYaw: Float
    package let inverted: Bool
    package var fields: [String: NBT] {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]), "Age": .int(baby ? -100 : 0),
            "OnGround": .byte(1), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ]
        if inverted { fields["CustomName"] = .string("Dinnerbone") }
        switch kind {
        case "cat", "wolf", "parrot": fields["Sitting"] = .byte(flags == 1 ? 1 : 0)
        case "fox":
            fields["Sitting"] = .byte(flags & 1 != 0 ? 1 : 0)
            fields["Sleeping"] = .byte(flags & 2 != 0 ? 1 : 0)
            fields["Crouching"] = .byte(flags & 4 != 0 ? 1 : 0)
        case "bat": fields["BatFlags"] = .byte(flags == 1 ? 1 : 0)
        case "camel": fields["LastPoseTick"] = .long(flags == 1 ? -1234 : 1234)
        case "armadillo": fields["state"] = .string(["idle", "scared", "rolling", "unrolling"][flags])
        case "shulker": fields["Peek"] = .byte(flags == 1 ? 65 : 0)
        case "enderman":
            if flags == 1 { fields["carriedBlockState"] = .compound(["Name": .string("minecraft:stone")]) }
        case "armor_stand":
            fields["Small"] = .byte(baby ? 1 : 0)
            if flags == 1 {
                let rotation = NBT.list(type: 5, [.float(20), .float(30), .float(40)])
                fields["Pose"] = .compound(["Head": rotation, "LeftArm": rotation, "RightLeg": rotation])
            }
        default: break
        }
        return fields
    }
    package var data: NBT { .compound(fields) }
    package var entity: WorldEntity {
        WorldEntity(id: "minecraft:" + kind, position: .zero, yaw: yaw, data: data, vehicle: .init(id: "minecraft:horse", yaw: 0))
    }
}
