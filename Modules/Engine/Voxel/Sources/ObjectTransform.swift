import Formats
import Foundation
import WorldModel
import simd

extension BlockTransform {
    package func vector(_ p: SIMD3<Double>) -> SIMD3<Double> {
        orientation.vector(p)
    }

    package func entity(_ node: NBT, size: SIMD3<Int>, dataVersion: Int? = nil, scope: ObjectAnchors.Scope = .structure) throws -> NBT {
        let attachment = try EntityAttachment.read(node, dataVersion: dataVersion)
        guard allowLoss || mirror || keepsUp || attachment?.kind == .knot || attachment?.kind == .frame else {
            throw WorldError.invalid("Creatures support horizontal rotations and mirrors; a tilted body requires an entity-specific model")
        }
        guard attachment?.kind != .painting || keepsVertical || allowLoss else {
            throw WorldError.invalid("Paintings need a wall-aligned mirror or horizontal rotation")
        }
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity") }
        let end = vector(SIMD3<Double>(Double(size.x), Double(size.y), Double(size.z)))
        let sourcePosition = try EntityTree.position(node, dataVersion: dataVersion)
        let p = vector(sourcePosition) - simd_min(end, .zero)
        fields["Pos"] = .list(type: 6, [.double(p.x), .double(p.y), .double(p.z)])
        if let rotation = fields["Rotation"] {
            let angles = rotation.items.compactMap(\.number)
            guard angles.count == 2, angles.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid entity rotation") }
            let yaw = angles[0] * .pi / 180
            let pitch = angles[1] * .pi / 180
            let v = vector(SIMD3(-sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch)))
            let rotated = EntityTransform.rotation(.compound(fields), yaw: atan2(-v.x, v.z) * 180 / .pi, pitch: asin(max(-1, min(1, -v.y))) * 180 / .pi)
            fields["Rotation"] = rotated["Rotation"]
        }
        if let motion = fields["Motion"] {
            let numbers = motion.items.compactMap(\.number)
            guard numbers.count == 3, numbers.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid entity motion") }
            let v = vector(SIMD3(numbers[0], numbers[1], numbers[2]))
            fields["Motion"] = .list(type: 6, [.double(v.x), .double(v.y), .double(v.z)])
        }
        if scope != .entity || attachment != nil,
            case .compound(let anchored) = try ObjectAnchors.map(
                .compound(fields), dataVersion: dataVersion, scope: scope, transform: { point($0, size: size) })
        {
            fields = anchored
        }
        if let attachment {
            let normal = direction(attachment.direction)
            let unsupported = attachment.kind == .painting && (normal == .up || normal == .down)
            let turned = try allowLoss && unsupported ? NBT.compound(fields) : attachment.transformed(.compound(fields), vector: vector)
            if case .compound(let values) = turned { fields = values }
            if let facing = try EntityAttachment.read(turned, dataVersion: dataVersion), facing.kind != .knot {
                if facing.kind == .painting, !(allowLoss && unsupported),
                    case .compound(let values) = try facing.reanchored(
                        .compound(fields), center: p, source: attachment, sourcePosition: sourcePosition, dataVersion: dataVersion)
                {
                    fields = values
                }
                fields["Rotation"] = EntityTransform.rotation(.compound(fields), yaw: facing.angles.x, pitch: facing.angles.y)["Rotation"]
            }
        }
        if let children = fields["Passengers"] {
            fields["Passengers"] = .list(
                type: 10, try children.compounds("Passengers").map { try entity($0, size: size, dataVersion: dataVersion, scope: scope) })
        }
        return .compound(fields)
    }

    package func blockEntity(
        _ object: BlockEntity, size: SIMD3<Int>, dataVersion: Int? = nil, allowed: [String: [String: Set<String>]] = [:]
    ) throws -> BlockEntity {
        guard case .compound(var fields) = object.data else { throw WorldError.invalid("Invalid block entity") }
        for key in ["Facing", "facing"] { if let value = fields[key] { fields[key] = try facing(value) } }
        if let rotation = fields["Rot"], let n = rotation.integer {
            let state = try state(BlockState(name: "minecraft:player_head", properties: ["rotation": String(n)]))
            fields["Rot"] = try rotation.replacingInteger(Int(state.properties["rotation"]!)!)
        }
        if case .compound(let anchored) = try ObjectAnchors.map(.compound(fields), dataVersion: dataVersion, transform: { point($0, size: size) }) {
            fields = anchored
        }
        if let text = fields["final_state"]?.text { fields["final_state"] = .string(try state(BlockState(identifier: text)).identifier) }
        if ["minecraft:piston", "piston"].contains(fields["id"]?.text ?? ""), let node = fields["blockState"] {
            guard case .compound(var payload) = node else { throw WorldError.invalid("Invalid moving piston block state") }
            let original = try StructureFormat.state(node)
            let transformed = try state(original, allowed: allowed[original.name] ?? [:])
            if transformed != original {
                payload["Properties"] = .compound(NBTCompound(transformed.properties.mapValues(NBT.string)))
                fields["blockState"] = .compound(payload)
            }
        }
        return BlockEntity(position: object.position, data: .compound(fields)).moved(to: point(object.position, size: size))
    }

    private func facing(_ value: NBT) throws -> NBT {
        if let name = value.text { return .string(direction(name)) }
        guard let index = value.integer, let facing = BlockDirection(minecraftOrdinal: index) else { throw WorldError.invalid("Invalid object facing") }
        return try value.replacingInteger(direction(facing).minecraftOrdinal)
    }

}
