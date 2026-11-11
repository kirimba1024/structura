import Foundation

extension NBTPath {
    package func replacing(in node: NBT, with replacement: NBT) throws -> NBT {
        func update(_ current: NBT, _ offset: Int) throws -> NBT {
            if offset == components.count {
                guard current.tag == replacement.tag else { throw WorldError.invalid("Keep the original NBT type when changing a value") }
                return replacement
            }
            switch (components[offset], current) {
            case (.key(let key), .compound(var fields)):
                guard let child = fields[key] else { throw WorldError.invalid("NBT field does not exist: \(key)") }
                fields[key] = try update(child, offset + 1)
                return .compound(fields)
            case (.index(let index), .list(let type, var values)):
                guard values.indices.contains(index) else { throw WorldError.invalid("NBT index is outside the list") }
                values[index] = try update(values[index], offset + 1)
                return .list(type: type, values)
            case (.index(let index), .bytes(var values)):
                guard index >= 0, index < values.count else { throw WorldError.invalid("NBT index is outside the byte array") }
                let dataIndex = values.index(values.startIndex, offsetBy: index)
                let updated = try update(.byte(Int8(bitPattern: values[dataIndex])), offset + 1)
                guard case .byte(let value) = updated else { throw WorldError.invalid("Invalid byte-array edit") }
                values[dataIndex] = UInt8(bitPattern: value)
                return .bytes(values)
            case (.index(let index), .ints(var values)):
                guard values.indices.contains(index) else { throw WorldError.invalid("NBT index is outside the integer array") }
                let updated = try update(.int(values[index]), offset + 1)
                guard case .int(let value) = updated else { throw WorldError.invalid("Invalid integer-array edit") }
                values[index] = value
                return .ints(values)
            case (.index(let index), .longs(var values)):
                guard values.indices.contains(index) else { throw WorldError.invalid("NBT index is outside the long array") }
                let updated = try update(.long(Int64(bitPattern: values[index])), offset + 1)
                guard case .long(let value) = updated else { throw WorldError.invalid("Invalid long-array edit") }
                values[index] = UInt64(bitPattern: value)
                return .longs(values)
            default: throw WorldError.invalid("NBT path does not match the existing data")
            }
        }
        return try update(node, 0)
    }
}
