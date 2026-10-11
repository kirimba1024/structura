import Foundation

extension NBTPath {
    package func replacing(in node: NBT,with replacement: NBT) throws -> NBT {
        func update(_ current: NBT,_ offset: Int) throws -> NBT {
            if offset == components.count {
                guard current.tag == replacement.tag else { throw WorldError.invalid("Keep the original NBT type when changing a value") }
                return replacement
            }
            switch (components[offset],current) {
            case (.key(let key),.compound(var fields)):
                guard let child = fields[key] else { throw WorldError.invalid("NBT field does not exist: \(key)") }
                fields[key] = try update(child,offset+1); return .compound(fields)
            case (.index(let i),.list(let type,var values)):
                guard values.indices.contains(i) else { throw WorldError.invalid("NBT index is outside the list") }
                values[i] = try update(values[i],offset+1); return .list(type: type,values)
            case (.index(let i),.bytes(var values)):
                guard values.indices.contains(i),case .byte(let n) = try update(.byte(Int8(bitPattern: values[i])),offset+1) else { throw WorldError.invalid("Invalid byte-array edit") }
                values[i] = UInt8(bitPattern: n); return .bytes(values)
            case (.index(let i),.ints(var values)):
                guard values.indices.contains(i),case .int(let n) = try update(.int(values[i]),offset+1) else { throw WorldError.invalid("Invalid integer-array edit") }
                values[i] = n; return .ints(values)
            case (.index(let i),.longs(var values)):
                guard values.indices.contains(i),case .long(let n) = try update(.long(Int64(bitPattern: values[i])),offset+1) else { throw WorldError.invalid("Invalid long-array edit") }
                values[i] = UInt64(bitPattern: n); return .longs(values)
            default: throw WorldError.invalid("NBT path does not match the existing data")
            }
        }
        return try update(node,0)
    }
}

