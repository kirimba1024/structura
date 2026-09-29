import Foundation
import simd

extension BlockTransform {
    func vector(_ p: SIMD3<Double>) -> SIMD3<Double> {
        if mirror { var result = p; result[axis.index] = -result[axis.index]; return result }
        switch axis { case .x: return SIMD3(p.x,-p.z,p.y); case .y: return SIMD3(-p.z,p.y,p.x); case .z: return SIMD3(-p.y,p.x,p.z) }
    }

    func entity(_ node: NBT,size: SIMD3<Int>) throws -> NBT {
        guard mirror || axis == .y else { throw WorldError.invalid("Creatures support horizontal rotations and mirrors; a tilted body requires an entity-specific model") }
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid entity") }
        let end = vector(SIMD3<Double>(Double(size.x),Double(size.y),Double(size.z)))
        let p = try vector(EntityTree.position(node))-simd_min(end,.zero)
        fields["Pos"] = .list(type: 6,[.double(p.x),.double(p.y),.double(p.z)])
        if let rotation = fields["Rotation"] {
            let angles = rotation.items.compactMap(\.number)
            guard angles.count == 2,angles.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid entity rotation") }
            let yaw = angles[0] * .pi/180,pitch = angles[1] * .pi/180
            let v = vector(SIMD3(-sin(yaw)*cos(pitch),-sin(pitch),cos(yaw)*cos(pitch)))
            fields["Rotation"] = .list(type: 5,[.float(Float(atan2(-v.x,v.z)*180 / .pi)),.float(Float(asin(max(-1,min(1,-v.y)))*180 / .pi))])
        }
        if let motion = fields["Motion"] {
            let numbers = motion.items.compactMap(\.number)
            guard numbers.count == 3,numbers.allSatisfy(\.isFinite) else { throw WorldError.invalid("Invalid entity motion") }
            let v = vector(SIMD3(numbers[0],numbers[1],numbers[2]))
            fields["Motion"] = .list(type: 6,[.double(v.x),.double(v.y),.double(v.z)])
        }
        if case .compound(let anchored) = try ObjectAnchors.map(.compound(fields),transform: { point($0,size: size) }) { fields = anchored }
        if mirror,axis != .y,let rotation = fields["ItemRotation"],let n = rotation.integer { fields["ItemRotation"] = try rotation.replacingInteger((8-n%8)%8) }
        let hanging = ["minecraft:painting","minecraft:item_frame","minecraft:glow_item_frame"].contains(fields["id"]?.text ?? "")
        for key in ["Facing","facing","Direction"] {
            if let value = fields[key] {
                let names = hanging && key != "Facing" ? ["south","west","north","east"] : ["down","up","north","south","west","east"]
                if let text = value.text {
                    let transformed = direction(text)
                    guard names.contains(transformed) else { throw WorldError.invalid("This entity cannot face the transformed direction") }
                    fields[key] = .string(transformed)
                } else if let number = value.integer,names.indices.contains(number),let target = names.firstIndex(of: direction(names[number])) { fields[key] = try value.replacingInteger(target) }
                else { throw WorldError.invalid("Invalid entity facing") }
            }
        }
        if let children = fields["Passengers"] { fields["Passengers"] = .list(type: 10,try children.compounds("Passengers").map { try entity($0,size: size) }) }
        return .compound(fields)
    }

    func blockEntity(_ object: BlockEntity,size: SIMD3<Int>) throws -> BlockEntity {
        guard case .compound(var fields) = object.data else { throw WorldError.invalid("Invalid block entity") }
        for key in ["Facing","facing"] { if let value = fields[key] { fields[key] = try facing(value) } }
        if let rotation = fields["Rot"],let n = rotation.integer {
            let state = try state(BlockState(name: "minecraft:player_head",properties: ["rotation":String(n)]))
            fields["Rot"] = try rotation.replacingInteger(Int(state.properties["rotation"]!)!)
        }
        if case .compound(let anchored) = try ObjectAnchors.map(.compound(fields),transform: { point($0,size: size) }) { fields = anchored }
        if let text = fields["final_state"]?.text { fields["final_state"] = .string(try state(BlockState(identifier: text)).identifier) }
        return BlockEntity(position: object.position,data: .compound(fields)).moved(to: point(object.position,size: size))
    }

    private func facing(_ value: NBT) throws -> NBT {
        if let name = value.text { return .string(direction(name)) }
        let names = ["down","up","north","south","west","east"]
        guard let index = value.integer,names.indices.contains(index),let next = names.firstIndex(of: direction(names[index])) else { throw WorldError.invalid("Invalid object facing") }
        return try value.replacingInteger(next)
    }


}

extension NBT {
    func replacingInteger(_ value: Int) throws -> NBT {
        switch self {
        case .byte: if let n = Int8(exactly: value) { return .byte(n) }
        case .short: if let n = Int16(exactly: value) { return .short(n) }
        case .int: if let n = Int32(exactly: value) { return .int(n) }
        case .long: return .long(Int64(value))
        default: break
        }
        throw WorldError.invalid("NBT integer does not fit its original type")
    }
}
