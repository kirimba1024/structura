import Foundation

package indirect enum NBT: Codable, Hashable, Sendable {
    case byte(Int8)
    case short(Int16)
    case int(Int32)
    case long(Int64)
    case float(Float)
    case double(Double)
    case bytes(Data)
    case string(String)
    case list(type: UInt8, [NBT])
    case compound(NBTCompound)
    case ints([Int32])
    case longs([UInt64])

    package static func compound(_ fields: [String: NBT]) -> NBT { .compound(NBTCompound(fields)) }

    package static func == (lhs: NBT, rhs: NBT) -> Bool {
        switch (lhs, rhs) {
        case (.byte(let leftValue), .byte(let rightValue)): leftValue == rightValue
        case (.short(let leftValue), .short(let rightValue)): leftValue == rightValue
        case (.int(let leftValue), .int(let rightValue)): leftValue == rightValue
        case (.long(let leftValue), .long(let rightValue)): leftValue == rightValue
        case (.float(let leftValue), .float(let rightValue)): leftValue.bitPattern == rightValue.bitPattern
        case (.double(let leftValue), .double(let rightValue)): leftValue.bitPattern == rightValue.bitPattern
        case (.bytes(let leftValue), .bytes(let rightValue)): leftValue == rightValue
        case (.string(let leftValue), .string(let rightValue)): NBTString(leftValue) == NBTString(rightValue)
        case (.list(let leftElementType, let leftValue), .list(let rightElementType, let rightValue)):
            leftElementType == rightElementType && leftValue == rightValue
        case (.compound(let leftValue), .compound(let rightValue)): leftValue == rightValue
        case (.ints(let leftValue), .ints(let rightValue)): leftValue == rightValue
        case (.longs(let leftValue), .longs(let rightValue)): leftValue == rightValue
        default: false
        }
    }

    package func hash(into hasher: inout Hasher) {
        var pendingValue: NBT? = self
        var containerStack: [NBTChildCursor] = []
        while pendingValue != nil || !containerStack.isEmpty {
            if let node = pendingValue {
                hasher.combine(node.tag)
                switch node {
                case .byte(let scalarValue): hasher.combine(scalarValue)
                case .short(let scalarValue): hasher.combine(scalarValue)
                case .int(let scalarValue): hasher.combine(scalarValue)
                case .long(let scalarValue): hasher.combine(scalarValue)
                case .float(let scalarValue): hasher.combine(scalarValue.bitPattern)
                case .double(let scalarValue): hasher.combine(scalarValue.bitPattern)
                case .bytes(let data): hasher.combine(data)
                case .string(let text): hasher.combine(NBTString(text))
                case .ints(let values): hasher.combine(values)
                case .longs(let values): hasher.combine(values)
                case .list(let elementType, let values):
                    hasher.combine(elementType)
                    hasher.combine(values.count)
                    if !values.isEmpty { containerStack.append(NBTChildCursor(node, depth: 0)) }
                case .compound(let fields):
                    hasher.combine(fields.count)
                    if !fields.isEmpty { containerStack.append(NBTChildCursor(node, depth: 0)) }
                }
                pendingValue = nil
            }
            if !containerStack.isEmpty {
                if let (fieldName, childValue) = containerStack[containerStack.count - 1].next() {
                    if let fieldName { hasher.combine(NBTString(fieldName)) }
                    pendingValue = childValue
                } else {
                    containerStack.removeLast()
                }
            }
        }
    }

    package subscript(_ name: String) -> NBT? {
        guard case .compound(let fields) = self else { return nil }
        return fields[name]
    }
    package func compounds(_ name: String) throws -> [NBT] {
        guard case .list(let type, let values) = self,
            type == 10 || values.isEmpty
        else { throw WorldError.invalid("Invalid compound list: \(name)") }
        return values
    }
    package var text: String? {
        if case .string(let value) = self { return value }
        return nil
    }
    package var items: [NBT] {
        if case .list(_, let value) = self { return value }
        return []
    }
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
        case .compound(let fields): fields.reduce(64) { $0 + $1.key.utf8.count + 64 + $1.value.byteCount }
        case .list(_, let values): values.reduce(32) { $0 + 32 + $1.byteCount }
        case .string(let value): value.utf8.count + 32
        case .bytes(let data): data.count + 32
        case .ints(let values): values.count * 4 + 32
        case .longs(let values): values.count * 8 + 32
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
