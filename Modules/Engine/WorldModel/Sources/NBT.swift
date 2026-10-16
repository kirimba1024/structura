import Foundation

package indirect enum NBT: Codable, Hashable, Sendable {
    case byte(Int8), short(Int16), int(Int32), long(Int64), float(Float), double(Double)
    case bytes(Data), string(String), list(type: UInt8, [NBT]), compound([String: NBT]), ints([Int32]), longs([UInt64])

    package static func == (lhs: NBT,rhs: NBT) -> Bool {
        switch (lhs,rhs) {
        case (.byte(let a),.byte(let b)): a == b
        case (.short(let a),.short(let b)): a == b
        case (.int(let a),.int(let b)): a == b
        case (.long(let a),.long(let b)): a == b
        case (.float(let a),.float(let b)): a.bitPattern == b.bitPattern
        case (.double(let a),.double(let b)): a.bitPattern == b.bitPattern
        case (.bytes(let a),.bytes(let b)): a == b
        case (.string(let a),.string(let b)): a == b
        case (.list(let at,let a),.list(let bt,let b)): at == bt && a == b
        case (.compound(let a),.compound(let b)): a == b
        case (.ints(let a),.ints(let b)): a == b
        case (.longs(let a),.longs(let b)): a == b
        default: false
        }
    }

    package func hash(into hasher: inout Hasher) {
        var current: NBT? = self,stack: [NBTChildCursor] = []
        while current != nil || !stack.isEmpty {
            if let value = current {
                hasher.combine(value.tag)
                switch value {
                case .byte(let n): hasher.combine(n)
                case .short(let n): hasher.combine(n)
                case .int(let n): hasher.combine(n)
                case .long(let n): hasher.combine(n)
                case .float(let n): hasher.combine(n.bitPattern)
                case .double(let n): hasher.combine(n.bitPattern)
                case .bytes(let data): hasher.combine(data)
                case .string(let text): hasher.combine(text)
                case .ints(let values): hasher.combine(values)
                case .longs(let values): hasher.combine(values)
                case .list(let type,let values):
                    hasher.combine(type); hasher.combine(values.count)
                    if !values.isEmpty { stack.append(NBTChildCursor(value,depth: 0)) }
                case .compound(let fields):
                    hasher.combine(fields.count)
                    if !fields.isEmpty { stack.append(NBTChildCursor(value,depth: 0)) }
                }
                current = nil
            }
            if !stack.isEmpty {
                if let (name,value) = stack[stack.count-1].next() {
                    if let name { hasher.combine(name) }
                    current = value
                } else { stack.removeLast() }
            }
        }
    }

    package subscript(_ name: String) -> NBT? {
        guard case .compound(let fields) = self else { return nil }
        return fields[name]
    }
    package func compounds(_ name: String) throws -> [NBT] {
        guard case .list(let type, let values) = self,
              type == 10 || values.isEmpty else { throw WorldError.invalid("Invalid compound list: \(name)") }
        return values
    }
    package var text: String? { if case .string(let value) = self { return value }; return nil }
    package var items: [NBT] { if case .list(_, let value) = self { return value }; return [] }
    package var number: Double? {
        switch self {
        case .byte(let value): Double(value)
        case .short(let value): Double(value)
        case .int(let value): Double(value)
        case .long(let value): Double(value)
        case .float(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }
}

extension NBT {
    package var integer: Int? {
        switch self {
        case .byte(let value): Int(value)
        case .short(let value): Int(value)
        case .int(let value): Int(value)
        case .long(let value): Int(exactly: value)
        case .float(let value): Int(exactly: value)
        case .double(let value): Int(exactly: value)
        default: nil
        }
    }
    package var byteCount: Int {
        switch self {
        case .compound(let fields): fields.reduce(64) { $0+$1.key.utf8.count+64+$1.value.byteCount }
        case .list(_,let values): values.reduce(32) { $0+32+$1.byteCount }
        case .string(let value): value.utf8.count+32
        case .bytes(let data): data.count+32
        case .ints(let values): values.count*4+32
        case .longs(let values): values.count*8+32
        default: 16
        }
    }

    package var tag: UInt8 {
        switch self {
        case .byte: 1
        case .short: 2
        case .int: 3
        case .long: 4
        case .float: 5
        case .double: 6
        case .bytes: 7
        case .string: 8
        case .list: 9
        case .compound: 10
        case .ints: 11
        case .longs: 12
        }
    }
}
