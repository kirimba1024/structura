import Foundation

package enum VillagerReferences {
    private static let keys = ["home", "job_site", "potential_job_site", "meeting_point"].flatMap { ["minecraft:" + $0, $0] }

    private static func identifier(_ name: String) -> NBTString { NBTString(name.contains(":") ? name : "minecraft:" + name) }

    package static func map(
        _ node: NBT, scope: ObjectAnchors.Scope, destinationDimension: String?, transform: (BlockPosition) throws -> BlockPosition
    ) throws -> NBT {
        guard scope != .entity, let sourceDimension = scope.dimension, !sourceDimension.isEmpty,
            let id = node["id"]?.text, identifier(id) == NBTString("minecraft:villager"), case .compound(var fields) = node,
            let original = fields["Brain"], case .compound(var brain) = original, let stored = brain["memories"], case .compound(var memories) = stored
        else { return node }
        for key in keys {
            guard let original = memories[key] else { continue }
            guard case .compound(var memory) = original, case .compound(var value)? = memory["value"],
                let dimension = value["dimension"]?.text, !dimension.isEmpty
            else { throw WorldError.invalid("Invalid villager memory: " + key) }
            if identifier(sourceDimension) != identifier(dimension) { continue }
            guard let position = value["pos"] else { throw WorldError.invalid("Invalid villager memory: " + key) }
            let coordinates = try elements(position).map { element -> Int in
                guard let number = scalar(element).javaNumberInt else { throw WorldError.invalid("Invalid villager memory: " + key) }
                return Int(number)
            }
            guard coordinates.count == 3 else { throw WorldError.invalid("Invalid villager memory: " + key) }
            let point = BlockPosition(x: coordinates[0], y: coordinates[1], z: coordinates[2])
            let next = try transform(point)
            guard let x = Int32(exactly: next.x), let y = Int32(exactly: next.y), let z = Int32(exactly: next.z) else {
                throw WorldError.invalid("Villager memory position is out of range")
            }
            if next != point { value["pos"] = try replacing(position, with: [x, y, z]) }
            if let destinationDimension, identifier(destinationDimension) != identifier(dimension) {
                value["dimension"] = .string(destinationDimension)
            }
            memory["value"] = .compound(value)
            memories[key] = .compound(memory)
        }
        brain["memories"] = .compound(memories)
        fields["Brain"] = .compound(brain)
        return .compound(fields)
    }

    private static func scalar(_ node: NBT) -> NBT {
        if case .compound(let fields) = node, fields.count == 1, let value = fields[""] { return value }
        return node
    }

    private static func elements(_ node: NBT) throws -> [NBT] {
        switch node {
        case .list(_, let values) where values.count == 3: return values
        case .ints(let values) where values.count == 3: return values.map(NBT.int)
        case .longs(let values) where values.count == 3: return values.map { .long(Int64(bitPattern: $0)) }
        case .bytes(let values) where values.count == 3: return values.map { .byte(Int8(bitPattern: $0)) }
        default: throw WorldError.invalid("Invalid villager memory position")
        }
    }

    private static func replacing(_ node: NBT, with coordinates: [Int32]) throws -> NBT {
        func number(_ original: NBT, _ value: Int) throws -> NBT {
            if case .compound(var fields) = original, fields.count == 1, let scalar = fields[""] {
                fields[""] = try number(scalar, value)
                return .compound(fields)
            }
            switch original {
            case .float:
                if let exact = Float(exactly: value) { return .float(exact) }
            case .double:
                if let exact = Double(exactly: value) { return .double(exact) }
            default: return try original.replacingInteger(value)
            }
            throw WorldError.invalid("Villager memory position does not fit its original type")
        }
        let changed = try zip(elements(node), coordinates).map { try number($0.0, Int($0.1)) }
        switch node {
        case .list(let type, _): return .list(type: type, changed)
        case .ints: return .ints(coordinates)
        case .longs: return .longs(coordinates.map { UInt64(bitPattern: Int64($0)) })
        case .bytes:
            return .bytes(
                Data(
                    try coordinates.map { value in
                        guard let exact = Int8(exactly: value) else { throw WorldError.invalid("Villager memory position does not fit its original type") }
                        return UInt8(bitPattern: exact)
                    }))
        default: throw WorldError.invalid("Invalid villager memory position")
        }
    }
}
