import Foundation
import WorldModel

package enum SNBT {
    package static func decode(_ text: String, check: () throws -> Void = {}) throws -> NBT {
        try check()
        guard text.utf8.count <= 64 << 20 else { throw WorldError.invalid("SNBT exceeds 64 MiB") }
        return try withoutActuallyEscaping(check) { check in
            var reader = Parser(text: Array(text.unicodeScalars), check: check)
            try check()
            let value = try reader.value(depth: 0)
            reader.spaces()
            guard reader.index == reader.text.count, case .compound = value else { throw WorldError.invalid("SNBT must contain one root compound") }
            return value
        }
    }

    package static func encode(_ value: NBT) throws -> String {
        try NBTWriter.validate(value.tag == 10 ? value : .compound(["value": value]))
        func quote(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\", options: .literal).replacingOccurrences(of: "\"", with: "\\\"", options: .literal) + "\""
        }
        func scalar(_ value: NBT) throws -> String {
            switch value {
            case .byte(let n): return "\(n)b"
            case .short(let n): return "\(n)s"
            case .int(let n): return String(n)
            case .long(let n): return "\(n)L"
            case .float(let n):
                guard n.isFinite else { throw WorldError.invalid("Non-finite NBT numbers cannot be edited as SNBT") }
                return "\(n)f"
            case .double(let n):
                guard n.isFinite else { throw WorldError.invalid("Non-finite NBT numbers cannot be edited as SNBT") }
                return "\(n)d"
            case .string(let s): return quote(s)
            case .bytes, .ints, .longs, .list, .compound: throw WorldError.invalid("Invalid scalar SNBT value")
            }
        }
        var result = ""
        var bytes = 0
        var current: (NBT, Int)? = (value, 0)
        var stack: [NBTChildCursor] = []
        func append(_ text: String) throws {
            bytes += text.utf8.count
            guard bytes <= 64 << 20 else { throw WorldError.invalid("SNBT exceeds 64 MiB") }
            result += text
        }
        func appendArray<C: Collection>(_ values: C, prefix: String, format: (C.Element) -> String) throws {
            let chunkSize = 8192
            var chunk = prefix
            chunk.reserveCapacity(min(chunkSize, values.count * 4 + 4))
            var first = true
            for value in values {
                if !first { chunk += "," }
                first = false
                chunk += format(value)
                if chunk.utf8.count >= chunkSize {
                    try append(chunk)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            try append(chunk)
            try append("]")
        }
        while current != nil || !stack.isEmpty {
            if let (value, depth) = current {
                switch value {
                case .compound(let fields):
                    try append(fields.isEmpty ? "{}" : "{")
                    if !fields.isEmpty { stack.append(NBTChildCursor(value, depth: depth)) }
                case .list(_, let items):
                    try append(items.isEmpty ? "[]" : "[")
                    if !items.isEmpty { stack.append(NBTChildCursor(value, depth: depth)) }
                case .bytes(let values): try appendArray(values, prefix: "[B;") { "\(Int8(bitPattern: $0))b" }
                case .ints(let values): try appendArray(values, prefix: "[I;") { String($0) }
                case .longs(let values): try appendArray(values, prefix: "[L;") { "\(Int64(bitPattern: $0))L" }
                default: try append(scalar(value))
                }
                current = nil
            }
            if !stack.isEmpty {
                let index = stack.count - 1
                let first = stack[index].index == 0
                let depth = stack[index].depth
                if let (name, value) = stack[index].next() {
                    if let name {
                        try append((first ? "\n" : ",\n") + String(repeating: "  ", count: depth + 1) + quote(name) + ": ")
                    } else if !first {
                        try append(", ")
                    }
                    current = (value, depth + 1)
                } else {
                    let frame = stack.removeLast()
                    if case .compound = frame.value { try append("\n" + String(repeating: "  ", count: depth) + "}") } else { try append("]") }
                }
            }
        }
        return result
    }

    private struct Parser {
        private static let escapes: [Unicode.Scalar: Unicode.Scalar] = [
            "n": "\n", "r": "\r", "t": "\t", "b": "\u{8}", "f": "\u{c}",
            "\\": "\\", "\"": "\"", "'": "'", "/": "/",
        ]
        let text: [Unicode.Scalar]
        let check: () throws -> Void
        var index = 0
        var nodes = 0
        private func string(in range: Range<Int>) -> String {
            String(String.UnicodeScalarView(text[range]))
        }
        private func unicodeUnit(at start: Int) -> UInt16? {
            guard start + 4 <= text.count else { return nil }
            var unit: UInt16 = 0
            for scalar in text[start..<start + 4] {
                let digit: UInt32
                switch scalar.value {
                case 48...57: digit = scalar.value - 48
                case 65...70: digit = scalar.value - 65 + 10
                case 97...102: digit = scalar.value - 97 + 10
                default: return nil
                }
                unit = unit << 4 | UInt16(digit)
            }
            return unit
        }
        mutating func spaces() { while index < text.count && text[index].properties.isWhitespace { index += 1 } }
        mutating func accept(_ c: Unicode.Scalar) -> Bool {
            spaces()
            guard index < text.count, text[index] == c else { return false }
            index += 1
            return true
        }
        mutating func expect(_ c: Unicode.Scalar) throws {
            guard accept(c) else { throw WorldError.invalid("Expected '\(c)' at SNBT character \(index+1)") }
        }
        private final class Container {
            let compound: Bool
            let depth: Int
            var type: Unicode.Scalar?
            var name = ""
            var fields = NBTCompound()
            var items: [NBT] = []
            init(compound: Bool, depth: Int) {
                self.compound = compound
                self.depth = depth
            }
            func result() throws -> NBT {
                if compound { return .compound(fields) }
                switch type {
                case "B":
                    return .bytes(
                        try Data(
                            items.map { value in
                                guard case .byte(let n) = value else { throw WorldError.invalid("Byte array requires byte values") }
                                return UInt8(bitPattern: n)
                            }))
                case "I":
                    return .ints(
                        try items.map { value in
                            guard case .int(let n) = value else { throw WorldError.invalid("Int array requires int values") }
                            return n
                        })
                case "L":
                    return .longs(
                        try items.map { value in
                            guard case .long(let n) = value else { throw WorldError.invalid("Long array requires long values") }
                            return UInt64(bitPattern: n)
                        })
                default:
                    let tag = items.first?.tag ?? 0
                    guard items.allSatisfy({ $0.tag == tag }) else { throw WorldError.invalid("NBT lists must contain one tag type") }
                    return .list(type: tag, items)
                }
            }
        }

        mutating func value(depth: Int) throws -> NBT {
            var depth = depth
            var value: NBT?
            var stack: [Container] = []
            while true {
                if value == nil {
                    nodes += 1
                    if nodes & 255 == 1 { try check() }
                    guard depth < NBTLimits.maximumDepth, nodes <= 1_000_000 else { throw WorldError.invalid("SNBT nesting or node limit exceeded") }
                    spaces()
                    guard index < text.count else { throw WorldError.invalid("Truncated SNBT") }
                    if accept("{") {
                        let frame = Container(compound: true, depth: depth)
                        if accept("}") {
                            value = .compound([:])
                        } else {
                            frame.name = try token(key: true)
                            try expect(":")
                            stack.append(frame)
                            depth += 1
                            continue
                        }
                    } else if accept("[") {
                        let frame = Container(compound: false, depth: depth)
                        spaces()
                        if index + 1 < text.count, ["B", "I", "L"].contains(text[index]), text[index + 1] == ";" {
                            frame.type = text[index]
                            index += 2
                        }
                        if accept("]") {
                            value = try frame.result()
                        } else {
                            stack.append(frame)
                            depth += 1
                            continue
                        }
                    } else {
                        value = try scalar()
                    }
                }
                guard let current = value else { throw WorldError.invalid("Invalid SNBT value") }
                guard let frame = stack.last else { return current }
                if frame.compound {
                    frame.fields[frame.name] = current
                    if accept("}") {
                        stack.removeLast()
                        value = try frame.result()
                    } else {
                        try expect(",")
                        frame.name = try token(key: true)
                        guard frame.fields[frame.name] == nil else { throw WorldError.invalid("Duplicate SNBT field: \(frame.name)") }
                        try expect(":")
                        depth = frame.depth + 1
                        value = nil
                    }
                } else {
                    frame.items.append(current)
                    if accept("]") {
                        stack.removeLast()
                        value = try frame.result()
                    } else {
                        try expect(",")
                        depth = frame.depth + 1
                        value = nil
                    }
                }
            }
        }

        mutating func scalar() throws -> NBT {
            if text[index] == "\"" || text[index] == "'" { return .string(try quoted()) }
            let token = try token(key: false)
            let lower = token.lowercased()
            if lower == "true" { return .byte(1) }
            if lower == "false" { return .byte(0) }
            let body = String(token.dropLast())
            if let last = lower.last, ["b", "s", "l", "f", "d"].contains(last), Double(body) != nil {
                switch last {
                case "b": if let n = Int8(body) { return .byte(n) }
                case "s": if let n = Int16(body) { return .short(n) }
                case "l": if let n = Int64(body) { return .long(n) }
                case "f": if let n = Float(body), n.isFinite { return .float(n) }
                case "d": if let n = Double(body), n.isFinite { return .double(n) }
                default: break
                }
                throw WorldError.invalid("SNBT number is outside its tag range: \(token)")
            }
            if let n = Int32(token) { return .int(n) }
            if let n = Double(token), n.isFinite {
                guard token.contains(".") || lower.contains("e") else { throw WorldError.invalid("Use L for a long integer: \(token)") }
                return .double(n)
            }
            return .string(token)
        }
        mutating func token(key: Bool) throws -> String {
            spaces()
            guard index < text.count else { throw WorldError.invalid("Truncated SNBT") }
            if text[index] == "\"" || text[index] == "'" { return try quoted() }
            let start = index
            while index < text.count, !text[index].properties.isWhitespace, ![",", "{", "}", "[", "]", ";"].contains(text[index]), !key || text[index] != ":" {
                if index & 4095 == 0 { try check() }
                index += 1
            }
            guard index > start else { throw WorldError.invalid("Expected SNBT value at character \(index+1)") }
            return string(in: start..<index)
        }
        mutating func quoted() throws -> String {
            let quote = text[index]
            index += 1
            var output = ""
            while index < text.count {
                if index & 4095 == 0 { try check() }
                let c = text[index]
                index += 1
                if c == quote { return output }
                if c != "\\" {
                    output.unicodeScalars.append(c)
                    continue
                }
                guard index < text.count else { break }
                let escape = text[index]
                index += 1
                if let value = Self.escapes[escape] {
                    output.unicodeScalars.append(value)
                    continue
                }
                guard escape == "u", let first = unicodeUnit(at: index) else {
                    throw WorldError.invalid("Invalid SNBT string escape")
                }
                index += 4
                var scalar = UInt32(first)
                if (0xd800...0xdbff).contains(first) {
                    guard index + 6 <= text.count, text[index] == "\\", text[index + 1] == "u",
                        let second = unicodeUnit(at: index + 2), (0xdc00...0xdfff).contains(second)
                    else { throw WorldError.invalid("Invalid SNBT surrogate pair") }
                    index += 6
                    scalar = 0x10000 + (UInt32(first) - 0xd800) * 1024 + UInt32(second) - 0xdc00
                }
                guard let value = UnicodeScalar(scalar) else { throw WorldError.invalid("Invalid SNBT Unicode scalar") }
                output.unicodeScalars.append(value)
            }
            throw WorldError.invalid("Unterminated SNBT string")
        }
    }
}

extension NBT {
    package func preservingEmptyListTypes(from original: NBT, entityRoot: Bool = false) throws -> NBT {
        try NBTTypePreservation.restore(self, from: original, entityRoot: entityRoot)
    }
}
