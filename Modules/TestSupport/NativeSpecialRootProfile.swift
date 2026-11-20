import WorldModel

package struct NativeSpecialRootProfile: Decodable, Sendable {
    package let kind: String
    package let state: Int
    package let baby: Bool
    package let yaw: Float
    package let pitch: Float
    package let inverted: Bool
    package let vehicle: String
    package let vehicleYaw: Float
    package let bodyYaw: Float
    package let peek: Int
    package let width: Float
    package let height: Float
    package let standingEyeHeight: Float
    package var fields: [String: NBT] {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "Age": .int(baby ? -100 : 0), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ]
        if inverted { fields["CustomName"] = .string("Dinnerbone") }
        if kind == "camel" {
            fields["LastPoseTick"] = .long(state == 1 ? -1234 : 1234)
        } else {
            fields["AttachFace"] = .byte(Int8(state))
            fields["Peek"] = .byte(Int8(peek))
        }
        return fields
    }
    package var entity: WorldEntity {
        WorldEntity(
            id: "minecraft:" + kind, position: .zero, yaw: yaw, data: .compound(fields),
            vehicle: vehicle == "none" ? nil : .init(id: "minecraft:" + vehicle, yaw: vehicleYaw))
    }
    package var gallery: Bool {
        yaw == 120 && vehicle == "horse" && (kind == "camel" || pitch == -35 && peek == 65)
    }
}
