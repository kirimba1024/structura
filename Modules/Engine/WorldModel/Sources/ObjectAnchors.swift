import Foundation

package enum ObjectAnchors {
    package enum Scope: Equatable, Codable, Sendable {
        case structure, entity
        case structureIn(String)

        package var dimension: String? {
            if case .structureIn(let dimension) = self { return dimension }
            return nil
        }

        package init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let name = try? value.decode(String.self) {
                switch name {
                case "structure": self = .structure
                case "entity": self = .entity
                default: throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown object coordinate scope")
                }
            } else {
                let fields = try value.decode([String: String].self)
                guard fields.count == 1, let dimension = fields["dimension"], !dimension.isEmpty else {
                    throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid structure reference dimension")
                }
                self = .structureIn(dimension)
            }
        }

        package func encode(to encoder: Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .structure: try value.encode("structure")
            case .entity: try value.encode("entity")
            case .structureIn(let dimension): try value.encode(["dimension": dimension])
            }
        }
    }
    private enum Role: Equatable, Sendable { case own, reference }
    private enum Storage: Sendable {
        case components([String])
        case position(String)
    }
    private struct Field: Sendable {
        let role: Role
        let storage: Storage
        let versions: Range<Int>
        var entityReference = false
    }
    private static let fields: [Field] =
        [
            Field(role: .own, storage: .components(["TileX", "TileY", "TileZ"]), versions: Int.min..<4325),
            Field(role: .own, storage: .position("block_pos"), versions: 4325..<Int.max),
            Field(role: .reference, storage: .components(["SleepingX", "SleepingY", "SleepingZ"]), versions: Int.min..<4325),
            Field(role: .reference, storage: .position("sleeping_pos"), versions: 4325..<Int.max),
            Field(role: .reference, storage: .components(["APX", "APY", "APZ"]), versions: Int.min..<3837),
            Field(role: .reference, storage: .components(["AX", "AY", "AZ"]), versions: Int.min..<4325),
            Field(role: .reference, storage: .position("anchor_pos"), versions: 4325..<Int.max),
            Field(role: .reference, storage: .components(["BoundX", "BoundY", "BoundZ"]), versions: Int.min..<4325),
            Field(role: .reference, storage: .position("bound_pos"), versions: 4325..<Int.max),
            Field(role: .reference, storage: .components(["HomePosX", "HomePosY", "HomePosZ"]), versions: Int.min..<4325),
            Field(role: .reference, storage: .position("home_pos"), versions: 4325..<Int.max),
            Field(role: .reference, storage: .components(["TravelPosX", "TravelPosY", "TravelPosZ"]), versions: Int.min..<4325),
            Field(role: .reference, storage: .position("Leash"), versions: Int.min..<3837, entityReference: true),
            Field(role: .reference, storage: .position("leash"), versions: 3837..<Int.max, entityReference: true),
        ]
        + [
            ("ExitPortal", "exit_portal"), ("BeamTarget", "beam_target"), ("FlowerPos", "flower_pos"),
            ("HivePos", "hive_pos"), ("PatrolTarget", "patrol_target"), ("WanderTarget", "wander_target"),
        ].flatMap { old, new in
            [
                Field(role: .reference, storage: .position(old), versions: Int.min..<3837),
                Field(role: .reference, storage: .position(new), versions: 3837..<Int.max),
            ]
        }
    private static let keyed: [String: Field] = Dictionary(
        uniqueKeysWithValues: fields.flatMap { field in
            switch field.storage {
            case .components(let keys): keys.map { ($0, field) }
            case .position(let key): [(key, field)]
            }
        })

    package static func ownPosition(in node: NBT, dataVersion: Int? = nil) throws -> BlockPosition? {
        guard case .compound(let values) = node else { throw WorldError.invalid("Invalid object compound") }
        let version = dataVersion ?? (values["block_pos"] == nil ? nil : 4325)
        for field in fields where field.role == .own && (version.map(field.versions.contains) ?? true) {
            if let position = try read(field, from: values) { return position }
        }
        return nil
    }

    package static func settingOwnPosition(in node: NBT, to point: BlockPosition, dataVersion: Int? = nil) throws -> NBT {
        guard case .compound(var values) = node else { throw WorldError.invalid("Invalid object compound") }
        if try ownPosition(in: node, dataVersion: dataVersion) != nil {
            return try map(node, dataVersion: dataVersion, scope: .entity) { _ in point }
        }
        if dataVersion.map({ $0 >= 4325 }) ?? (values["block_pos"] != nil) {
            values["block_pos"] = try positionArray(point)
        } else {
            for (key, value) in zip(["TileX", "TileY", "TileZ"], [point.x, point.y, point.z]) {
                guard let integer = Int32(exactly: value) else { throw WorldError.invalid("Object anchor is out of range") }
                values[key] = .int(integer)
            }
        }
        return .compound(values)
    }

    package static func map(
        _ node: NBT, dataVersion: Int? = nil, scope: Scope = .structure, destinationDimension: String? = nil,
        transform: (BlockPosition) throws -> BlockPosition
    ) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid object compound") }
        let version = dataVersion ?? (fields["block_pos"] == nil ? nil : 4325)
        for key in fields.keys {
            guard let field = keyed[key], scope != .entity || field.role == .own, version.map(field.versions.contains) ?? true else { continue }
            if case .components(let keys) = field.storage, key != keys[0], fields[keys[0]] != nil { continue }
            guard let position = try read(field, from: fields) else { continue }
            let next = try transform(position)
            guard [next.x, next.y, next.z].allSatisfy({ Int32(exactly: $0) != nil }) else { throw WorldError.invalid("Object anchor is out of range") }
            switch field.storage {
            case .components(let keys):
                for (key, value) in zip(keys, [next.x, next.y, next.z]) { fields[key] = try fields[key]!.replacingInteger(value) }
            case .position(let key):
                if case .compound(var values)? = fields[key] {
                    for (component, value) in zip(["X", "Y", "Z"], [next.x, next.y, next.z]) {
                        values[component] = try values[component]!.replacingInteger(value)
                    }
                    fields[key] = .compound(values)
                } else {
                    fields[key] = try positionArray(next)
                }
            }
        }
        return try VillagerReferences.map(.compound(fields), scope: scope, destinationDimension: destinationDimension, transform: transform)
    }

    private static func read(_ field: Field, from fields: NBTCompound) throws -> BlockPosition? {
        func components(_ keys: [String], in values: NBTCompound) throws -> BlockPosition? {
            guard keys.contains(where: { values[$0] != nil }) else { return nil }
            let integers = keys.compactMap { values[$0]?.integer }
            guard integers.count == 3, integers.allSatisfy({ Int32(exactly: $0) != nil }) else {
                throw WorldError.invalid("Invalid or incomplete object anchor")
            }
            return BlockPosition(x: integers[0], y: integers[1], z: integers[2])
        }
        switch field.storage {
        case .components(let keys): return try components(keys, in: fields)
        case .position(let key):
            guard let value = fields[key] else { return nil }
            if case .compound(let values) = value {
                if field.entityReference, values["UUID"] != nil || values["UUIDMost"] != nil || values["UUIDLeast"] != nil { return nil }
                guard let point = try components(["X", "Y", "Z"], in: values) else { throw WorldError.invalid("Invalid object anchor: " + key) }
                return point
            }
            if case .ints(let values) = value {
                if field.entityReference, values.count == 4 { return nil }
                guard values.count == 3 else { throw WorldError.invalid("Invalid object anchor: " + key) }
                return BlockPosition(x: Int(values[0]), y: Int(values[1]), z: Int(values[2]))
            }
            throw WorldError.invalid("Invalid object anchor: " + key)
        }
    }

    private static func positionArray(_ point: BlockPosition) throws -> NBT {
        guard let x = Int32(exactly: point.x), let y = Int32(exactly: point.y), let z = Int32(exactly: point.z) else {
            throw WorldError.invalid("Object anchor is out of range")
        }
        return .ints([x, y, z])
    }
}
