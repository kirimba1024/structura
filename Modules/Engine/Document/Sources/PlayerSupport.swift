import Formats
import Foundation
import WorldModel

package struct PlayerDestination: Equatable, Sendable {
    package let position: SIMD3<Double>
    package let dimension: String

    package init(position: SIMD3<Double>, dimension: String) {
        self.position = position
        self.dimension = dimension
    }
}

package enum PlayerSupport {
    package static func destination(x: String, y: String, z: String, dimension: String) throws -> PlayerDestination {
        guard let x = Double(x), let y = Double(y), let z = Double(z) else { throw WorldError.invalid("Enter a number for X, Y and Z") }
        let point = SIMD3(x, y, z)
        guard CoordinateLimits.contains(point) else { throw WorldError.invalid("Keep coordinates inside the supported world range") }
        return PlayerDestination(position: point, dimension: try dimensionID(dimension))
    }

    package static func deathLocation(_ root: NBT) throws -> PlayerDestination {
        guard let location = root["LastDeathLocation"] else { throw WorldError.invalid("No last death location is saved in this profile") }
        guard case .ints(let values)? = location["pos"], values.count == 3, let dimension = location["dimension"]?.text else {
            throw WorldError.invalid("The saved last death location has an unfamiliar format. Review LastDeathLocation in Fields.")
        }
        let point = SIMD3(Double(values[0]), Double(values[1]), Double(values[2]))
        guard CoordinateLimits.contains(point) else { throw WorldError.invalid("The saved last death location is outside the supported world range") }
        return PlayerDestination(position: point, dimension: try dimensionID(dimension))
    }

    package static func move(_ root: NBT, to destination: PlayerDestination) throws -> NBT {
        guard case .compound(var fields) = root, case .list(let type, let values)? = fields["Pos"], values.count == 3 else {
            throw WorldError.invalid("Keep a valid player Pos list of three numbers")
        }
        guard CoordinateLimits.contains(destination.position) else { throw WorldError.invalid("Keep coordinates inside the supported world range") }
        let dimension = try dimensionID(destination.dimension)
        switch fields["Dimension"] {
        case .string?: fields["Dimension"] = .string(dimension)
        case .byte?, .short?, .int?, .long?:
            let legacy = ["minecraft:overworld": 0, "minecraft:the_nether": -1, "minecraft:the_end": 1]
            guard let value = legacy[dimension], let original = fields["Dimension"] else {
                throw WorldError.invalid("This profile stores a numeric dimension and cannot use a custom dimension")
            }
            fields["Dimension"] = try NBTOutline.value(String(value), like: original)
        default: throw WorldError.invalid("The player dimension has an unfamiliar format. Review Dimension in Fields.")
        }
        fields["Pos"] = .list(
            type: type,
            try values.enumerated().map { axis, value in
                guard value.number != nil else { throw WorldError.invalid("Keep a valid player Pos list of three numbers") }
                return try NBTOutline.value(String(destination.position[axis]), like: value)
            })
        if let motion = fields["Motion"] {
            guard case .list(let motionType, let motionValues) = motion, motionValues.count == 3, motionValues.allSatisfy({ $0.number != nil }) else {
                throw WorldError.invalid("The player's Motion has an unfamiliar format. Review it in Fields before moving.")
            }
            fields["Motion"] = .list(type: motionType, try motionValues.map { try NBTOutline.value("0", like: $0) })
        }
        if let fall = fields["FallDistance"] {
            guard fall.number != nil else { throw WorldError.invalid("The player's FallDistance has an unfamiliar format. Review it in Fields before moving.") }
            fields["FallDistance"] = try NBTOutline.value("0", like: fall)
        }
        guard fields["RootVehicle"] == nil, fields["Riding"] == nil else {
            throw WorldError.invalid("This player is saved in a vehicle. Review RootVehicle or Riding in Fields before moving.")
        }
        let sleeping = ["SleepingX", "SleepingY", "SleepingZ"]
        if sleeping.contains(where: { fields[$0] != nil }) {
            guard sleeping.allSatisfy({ fields[$0]?.number != nil }) else {
                throw WorldError.invalid("The player's sleeping position has an unfamiliar format. Review SleepingX/Y/Z in Fields before moving.")
            }
            for key in sleeping { fields.removeValue(forKey: key) }
        }
        if let timer = fields["SleepTimer"] {
            guard timer.number != nil else {
                throw WorldError.invalid("The player's SleepTimer has an unfamiliar format. Review it in Fields before moving.")
            }
            fields["SleepTimer"] = try NBTOutline.value("0", like: timer)
        }
        return .compound(fields)
    }

    package static func restoreInventory(_ root: NBT, from backup: NBT, enderChest: Bool = false) throws -> NBT {
        guard case .compound(var fields) = root else { throw WorldError.invalid("Player NBT must remain a compound") }
        let key = enderChest ? "EnderItems" : "Inventory"
        guard let items = backup[key], case .list(let type, let entries) = items, type == 10 || entries.isEmpty && type == 0,
            entries.allSatisfy({
                if case .compound = $0 { return true }
                return false
            })
        else {
            throw WorldError.invalid("The backup has no readable \(enderChest ? "Ender chest" : "Inventory") list; the current items were kept")
        }
        fields[key] = items
        if !enderChest {
            for key in ["equipment", "SelectedItemSlot"] {
                if let value = backup[key] {
                    fields[key] = value
                } else if fields[key] != nil {
                    throw WorldError.invalid("The backup is missing \(key); the current inventory was kept")
                }
            }
        }
        return .compound(fields)
    }

    private static func dimensionID(_ text: String) throws -> String {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let namespace = parts.count == 2 ? parts[0] : Substring("minecraft")
        let path = parts.last ?? ""
        let base = Set("abcdefghijklmnopqrstuvwxyz0123456789_.-")
        guard (1...2).contains(parts.count), !namespace.isEmpty, !path.isEmpty,
            namespace.allSatisfy(base.contains), path.allSatisfy({ base.contains($0) || $0 == "/" })
        else {
            throw WorldError.invalid("Enter a dimension ID such as minecraft:overworld")
        }
        return String(namespace) + ":" + path
    }
}
