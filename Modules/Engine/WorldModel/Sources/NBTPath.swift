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

    package init(_ text: String) throws {
        let scalars = Array(text.unicodeScalars)
        var cursor = 0
        var result: [Component] = []
        while cursor < scalars.count {
            let start = cursor
            while cursor < scalars.count, scalars[cursor] != ".", scalars[cursor] != "[" { cursor += 1 }
            guard cursor > start else { throw WorldError.invalid("NBT paths use field names and [list indices]") }
            let name = String(String.UnicodeScalarView(scalars[start..<cursor]))
            result.append(.key(name))
            while cursor < scalars.count, scalars[cursor] == "[" {
                cursor += 1
                let start = cursor
                while cursor < scalars.count, scalars[cursor] != "]" { cursor += 1 }
                let digits = String(String.UnicodeScalarView(scalars[start..<cursor]))
                guard cursor < scalars.count, let index = Int(digits), index >= 0 else {
                    throw WorldError.invalid("Invalid NBT list index")
                }
                result.append(.index(index))
                cursor += 1
            }
            if cursor < scalars.count {
                guard scalars[cursor] == ".", cursor + 1 < scalars.count else { throw WorldError.invalid("Invalid NBT path") }
                cursor += 1
            }
            guard result.count <= 64 else { throw WorldError.invalid("NBT path is too deep") }
        }
        guard !result.isEmpty else { throw WorldError.invalid("NBT path is empty") }
        components = result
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
