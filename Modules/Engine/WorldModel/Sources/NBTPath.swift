import Foundation

package struct NBTPath: Sendable {
    package enum Component: Hashable, Sendable {
        case key(String)
        case index(Int)

        package static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.key(let left), .key(let right)): NBTString(left) == NBTString(right)
            case (.index(let left), .index(let right)): left == right
            default: false
            }
        }

        package func hash(into hasher: inout Hasher) {
            switch self {
            case .key(let name):
                hasher.combine(0)
                hasher.combine(NBTString(name))
            case .index(let index):
                hasher.combine(1)
                hasher.combine(index)
            }
        }
    }
    package let components: [Component]

    package init(components: [Component]) { self.components = components }

    package var text: String {
        var result = ""
        for component in components {
            switch component {
            case .key(let key):
                let bare =
                    !key.isEmpty
                    && key.unicodeScalars.allSatisfy {
                        !".[]\"\\".unicodeScalars.contains($0) && !$0.properties.isWhitespace && $0.properties.generalCategory != .control
                    }
                if bare {
                    if !result.isEmpty { result += "." }
                    result += key
                } else {
                    result += "[" + Self.quoted(key) + "]"
                }
            case .index(let index): result += "[\(index)]"
            }
        }
        return result
    }

    package init(_ text: String) throws {
        let scalars = Array(text.unicodeScalars)
        var cursor = 0
        var result: [Component] = []
        var expectsField = true
        while cursor < scalars.count {
            if scalars[cursor] == "[" {
                guard !expectsField || result.isEmpty else { throw WorldError.invalid("Invalid NBT path") }
                cursor += 1
                if cursor < scalars.count, scalars[cursor] == "\"" {
                    let start = cursor
                    cursor += 1
                    while cursor < scalars.count, scalars[cursor] != "\"" {
                        cursor += scalars[cursor] == "\\" ? 2 : 1
                    }
                    guard cursor < scalars.count else { throw WorldError.invalid("Unterminated quoted NBT field") }
                    cursor += 1
                    let literal = String(String.UnicodeScalarView(scalars[start..<cursor]))
                    guard let name = try? JSONDecoder().decode(String.self, from: Data(literal.utf8)) else {
                        throw WorldError.invalid("Invalid quoted NBT field")
                    }
                    result.append(.key(name))
                } else {
                    let start = cursor
                    while cursor < scalars.count, scalars[cursor] != "]" { cursor += 1 }
                    let digits = String(String.UnicodeScalarView(scalars[start..<cursor]))
                    guard let index = Int(digits), index >= 0 else { throw WorldError.invalid("Invalid NBT list index") }
                    result.append(.index(index))
                }
                guard cursor < scalars.count, scalars[cursor] == "]" else { throw WorldError.invalid("Invalid NBT path") }
                cursor += 1
            } else {
                guard expectsField else { throw WorldError.invalid("Invalid NBT path") }
                let start = cursor
                while cursor < scalars.count, scalars[cursor] != ".", scalars[cursor] != "[" { cursor += 1 }
                guard cursor > start else { throw WorldError.invalid("NBT paths use fields, [indices] and [\"quoted keys\"]") }
                result.append(.key(String(String.UnicodeScalarView(scalars[start..<cursor]))))
            }
            expectsField = false
            if cursor < scalars.count, scalars[cursor] == "." {
                guard cursor + 1 < scalars.count else { throw WorldError.invalid("Invalid NBT path") }
                cursor += 1
                expectsField = true
            }
            guard result.count <= 64 else { throw WorldError.invalid("NBT path is too deep") }
        }
        guard !result.isEmpty else { throw WorldError.invalid("NBT path is empty") }
        components = result
    }

    private static func quoted(_ key: String) -> String {
        var result = "\""
        for scalar in key.unicodeScalars {
            switch scalar {
            case "\"", "\\":
                result += "\\"
                result.unicodeScalars.append(scalar)
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}" {
                    let hex = String(scalar.value, radix: 16)
                    result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }

    package func value(in node: NBT) -> NBT? {
        var current = node
        for part in components {
            switch part {
            case .key(let key):
                guard let next = current[key] else { return nil }
                current = next
            case .index(let index):
                switch current {
                case .list(_, let values):
                    guard values.indices.contains(index) else { return nil }
                    current = values[index]
                case .bytes(let values):
                    guard index >= 0, index < values.count else { return nil }
                    let dataIndex = values.index(values.startIndex, offsetBy: index)
                    current = .byte(Int8(bitPattern: values[dataIndex]))
                case .ints(let values):
                    guard values.indices.contains(index) else { return nil }
                    current = .int(values[index])
                case .longs(let values):
                    guard values.indices.contains(index) else { return nil }
                    current = .long(Int64(bitPattern: values[index]))
                default: return nil
                }
            }
        }
        return current
    }
}
