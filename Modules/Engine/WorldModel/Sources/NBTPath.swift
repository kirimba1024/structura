import Foundation

package struct NBTPath: Sendable {
    package enum Component: Hashable, Sendable { case key(String),index(Int) }
    package let components: [Component]

    package init(components: [Component]) { self.components = components }

    package init(_ text: String) throws {
        let chars = Array(text)
        var cursor = 0,result: [Component] = []
        while cursor < chars.count {
            let start = cursor
            while cursor < chars.count,chars[cursor] != ".",chars[cursor] != "[" { cursor += 1 }
            guard cursor > start else { throw WorldError.invalid("NBT paths use field names and [list indices]") }
            result.append(.key(String(chars[start..<cursor])))
            while cursor < chars.count,chars[cursor] == "[" {
                cursor += 1; let start = cursor
                while cursor < chars.count,chars[cursor] != "]" { cursor += 1 }
                guard cursor < chars.count,let index = Int(String(chars[start..<cursor])),index >= 0 else { throw WorldError.invalid("Invalid NBT list index") }
                result.append(.index(index)); cursor += 1
            }
            if cursor < chars.count {
                guard chars[cursor] == ".",cursor+1 < chars.count else { throw WorldError.invalid("Invalid NBT path") }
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
            case .key(let key): guard let next = current[key] else { return nil }; current = next
            case .index(let i):
                switch current {
                case .list(_,let values): guard values.indices.contains(i) else { return nil }; current = values[i]
                case .bytes(let values): guard values.indices.contains(i) else { return nil }; current = .byte(Int8(bitPattern: values[i]))
                case .ints(let values): guard values.indices.contains(i) else { return nil }; current = .int(values[i])
                case .longs(let values): guard values.indices.contains(i) else { return nil }; current = .long(Int64(bitPattern: values[i]))
                default: return nil
                }
            }
        }
        return current
    }
}
