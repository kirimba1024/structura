import WorldModel

package struct NativeNamedRootProfile: Decodable, Sendable {
    package let kind: String
    package let field: String
    package let type: String
    package let value: String
    package let state: Int
    package let named: Bool
    package let rider: Bool
    package let pitch: Float
    package let modelKey: String
    package let width: Float
    package let height: Float
    package let eye: Float

    package func fields(yaw: Float = 137, death: Int16 = 0) throws -> [String: NBT] {
        var result: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Rotation": .list(type: 5, [.float(yaw), .float(pitch)]),
            "DeathTime": .short(death), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ]
        result[field] = try Self.tag(type: type, value: value)
        if named { result["CustomName"] = .string("Dinnerbone") }
        return result
    }

    package func entity(yaw: Float = 137, death: Int16 = 0) throws -> WorldEntity {
        WorldEntity(
            id: "minecraft:" + kind, position: .zero, yaw: yaw, data: .compound(try fields(yaw: yaw, death: death)),
            vehicle: rider ? .init(id: "minecraft:horse", yaw: 25) : nil)
    }

    package var gallery: Bool {
        guard type == "int", rider, pitch == 30 else { return false }
        switch kind {
        case "pufferfish": return ["0", "1", "2"].contains(value)
        case "slime", "magma_cube": return ["0", "3"].contains(value)
        case "phantom": return ["0", "5"].contains(value)
        case "wither": return ["0", "220"].contains(value)
        default: return false
        }
    }

    package static func tag(type: String, value: String) throws -> NBT {
        let result: NBT?
        switch type {
        case "byte": result = Int8(value).map(NBT.byte)
        case "short": result = Int16(value).map(NBT.short)
        case "int": result = Int32(value).map(NBT.int)
        case "long": result = Int64(value).map(NBT.long)
        case "float": result = number(value).map { .float(Float($0)) }
        case "double": result = number(value).map(NBT.double)
        case "string": result = .string(value)
        default: result = nil
        }
        guard let result else { throw WorldError.invalid("Invalid native numeric input: \(type):\(value)") }
        return result
    }

    private static func number(_ value: String) -> Double? {
        switch value {
        case "NaN": .nan
        case "Infinity": .infinity
        case "-Infinity": -.infinity
        default: Double(value)
        }
    }
}
