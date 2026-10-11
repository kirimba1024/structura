import Foundation

package enum ObjectAnchors {
    package static func map(_ node: NBT,transform: (BlockPosition) throws -> BlockPosition) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid object compound") }
        func coordinates(_ fields: inout [String: NBT],_ keys: [String]) throws {
            guard keys.contains(where: { fields[$0] != nil }) else { return }
            let values = keys.compactMap { fields[$0]?.integer }
            guard values.count == 3,values.allSatisfy({ Int32(exactly: $0) != nil }) else { throw WorldError.invalid("Invalid or incomplete object anchor") }
            let p = try transform(BlockPosition(x: values[0],y: values[1],z: values[2]))
            for (key,value) in zip(keys,[p.x,p.y,p.z]) { fields[key] = try fields[key]!.replacingInteger(value) }
        }
        for keys in [["TileX","TileY","TileZ"],["SleepingX","SleepingY","SleepingZ"],["APX","APY","APZ"],["BoundX","BoundY","BoundZ"]] { try coordinates(&fields,keys) }
        for key in ["Leash","leash","ExitPortal","BeamTarget","FlowerPos","HivePos","PatrolTarget","WanderTarget"] {
            if case .compound(var anchor)? = fields[key] { try coordinates(&anchor,["X","Y","Z"]); fields[key] = .compound(anchor) }
            else if case .ints(let values)? = fields[key],values.count == 3 {
                let p = try transform(BlockPosition(x: Int(values[0]),y: Int(values[1]),z: Int(values[2])))
                guard let x = Int32(exactly: p.x),let y = Int32(exactly: p.y),let z = Int32(exactly: p.z) else { throw WorldError.invalid("Object anchor is out of range") }
                fields[key] = .ints([x,y,z])
            }
        }
        return .compound(fields)
    }
}
