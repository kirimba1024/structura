import WorldModel
import Foundation

package enum SNBT {
    package static func decode(_ text: String,check: () throws -> Void = {}) throws -> NBT {
        try check()
        guard text.utf8.count <= 64 << 20 else { throw WorldError.invalid("SNBT exceeds 64 MiB") }
        return try withoutActuallyEscaping(check) { check in
            var reader = Parser(text: Array(text),check: check)
            try check()
            let value = try reader.value(depth: 0)
            reader.spaces()
            guard reader.index == reader.text.count,case .compound = value else { throw WorldError.invalid("SNBT must contain one root compound") }
            return value
        }
    }

    package static func encode(_ value: NBT) throws -> String {
        _ = try NBTWriter.encode(value.tag == 10 ? value : .compound(["value":value]))
        func quote(_ text: String) -> String {
            "\""+text.replacingOccurrences(of: "\\",with: "\\\\").replacingOccurrences(of: "\"",with: "\\\"")+"\""
        }
        func render(_ value: NBT,depth: Int) throws -> String {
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
            case .bytes(let bytes): return "[B;"+bytes.map { "\(Int8(bitPattern: $0))b" }.joined(separator: ",")+"]"
            case .ints(let values): return "[I;"+values.map(String.init).joined(separator: ",")+"]"
            case .longs(let values): return "[L;"+values.map { "\(Int64(bitPattern: $0))L" }.joined(separator: ",")+"]"
            case .list(_,let values): return try "["+values.map { try render($0,depth: depth+1) }.joined(separator: ", ")+"]"
            case .compound(let fields):
                if fields.isEmpty { return "{}" }
                let indent = String(repeating: "  ",count: depth+1),end = String(repeating: "  ",count: depth)
                return try "{\n"+fields.keys.sorted().map { try indent+quote($0)+": "+render(fields[$0]!,depth: depth+1) }.joined(separator: ",\n")+"\n"+end+"}"
            }
        }
        let result = try render(value,depth: 0)
        guard result.utf8.count <= 64 << 20 else { throw WorldError.invalid("SNBT exceeds 64 MiB") }
        return result
    }

    private struct Parser {
        let text: [Character]
        let check: () throws -> Void
        var index = 0
        var nodes = 0
        mutating func spaces() { while index < text.count && text[index].isWhitespace { index += 1 } }
        mutating func accept(_ c: Character) -> Bool {
            spaces()
            guard index < text.count,text[index] == c else { return false }
            index += 1; return true
        }
        mutating func expect(_ c: Character) throws {
            guard accept(c) else { throw WorldError.invalid("Expected '\(c)' at SNBT character \(index+1)") }
        }
        mutating func value(depth: Int) throws -> NBT {
            nodes += 1
            if nodes & 255 == 1 { try check() }
            guard depth < 64,nodes <= 1_000_000 else { throw WorldError.invalid("SNBT nesting or node limit exceeded") }
            spaces()
            guard index < text.count else { throw WorldError.invalid("Truncated SNBT") }
            if accept("{") {
                var fields: [String: NBT] = [:]
                if accept("}") { return .compound(fields) }
                repeat {
                    let key = try token(key: true)
                    guard fields[key] == nil else { throw WorldError.invalid("Duplicate SNBT field: \(key)") }
                    try expect(":"); fields[key] = try value(depth: depth+1)
                    if accept("}") { return .compound(fields) }
                    try expect(",")
                } while true
            }
            if accept("[") {
                spaces()
                var type: Character?
                if index+1 < text.count,["B","I","L"].contains(text[index]),text[index+1] == ";" {
                    type = text[index]; index += 2
                }
                var values: [NBT] = []
                if !accept("]") {
                    repeat {
                        values.append(try value(depth: depth+1))
                        if accept("]") { break }
                        try expect(",")
                    } while true
                }
                switch type {
                case "B":
                    return .bytes(try Data(values.map { value in guard case .byte(let n) = value else { throw WorldError.invalid("Byte array requires byte values") }; return UInt8(bitPattern: n) }))
                case "I":
                    return .ints(try values.map { value in guard case .int(let n) = value else { throw WorldError.invalid("Int array requires int values") }; return n })
                case "L":
                    return .longs(try values.map { value in guard case .long(let n) = value else { throw WorldError.invalid("Long array requires long values") }; return UInt64(bitPattern: n) })
                default:
                    let tag = values.first?.tag ?? 0
                    guard values.allSatisfy({ $0.tag == tag }) else { throw WorldError.invalid("NBT lists must contain one tag type") }
                    return .list(type: tag,values)
                }
            }
            if text[index] == "\"" || text[index] == "'" { return .string(try quoted()) }
            let token = try token(key: false),lower = token.lowercased()
            if lower == "true" { return .byte(1) }
            if lower == "false" { return .byte(0) }
            let body = String(token.dropLast())
            if let last = lower.last,["b","s","l","f","d"].contains(last),Double(body) != nil {
                switch last {
                case "b": if let n = Int8(body) { return .byte(n) }
                case "s": if let n = Int16(body) { return .short(n) }
                case "l": if let n = Int64(body) { return .long(n) }
                case "f": if let n = Float(body),n.isFinite { return .float(n) }
                case "d": if let n = Double(body),n.isFinite { return .double(n) }
                default: break
                }
                throw WorldError.invalid("SNBT number is outside its tag range: \(token)")
            }
            if let n = Int32(token) { return .int(n) }
            if let n = Double(token),n.isFinite {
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
            while index < text.count,!text[index].isWhitespace,![",","{","}","[","]",";"].contains(text[index]),(!key || text[index] != ":") {
                if index & 4095 == 0 { try check() }
                index += 1
            }
            guard index > start else { throw WorldError.invalid("Expected SNBT value at character \(index+1)") }
            return String(text[start..<index])
        }
        mutating func quoted() throws -> String {
            let quote = text[index]; index += 1
            var output = ""
            while index < text.count {
                if index & 4095 == 0 { try check() }
                let c = text[index]; index += 1
                if c == quote { return output }
                if c != "\\" { output.append(c); continue }
                guard index < text.count else { break }
                let escape = text[index]; index += 1
                if let value: Character = ["n":"\n","r":"\r","t":"\t","b":"\u{8}","f":"\u{c}","\\":"\\","\"":"\"","'":"'","/":"/"][escape] { output.append(value); continue }
                guard escape == "u",index+4 <= text.count,let first = UInt16(String(text[index..<index+4]),radix: 16) else { throw WorldError.invalid("Invalid SNBT string escape") }
                index += 4
                var scalar = UInt32(first)
                if (0xd800...0xdbff).contains(first) {
                    guard index+6 <= text.count,text[index] == "\\",text[index+1] == "u",let second = UInt16(String(text[index+2..<index+6]),radix: 16),(0xdc00...0xdfff).contains(second) else { throw WorldError.invalid("Invalid SNBT surrogate pair") }
                    index += 6; scalar = 0x10000+(UInt32(first)-0xd800)*1024+UInt32(second)-0xdc00
                }
                guard let value = UnicodeScalar(scalar) else { throw WorldError.invalid("Invalid SNBT Unicode scalar") }
                output.unicodeScalars.append(value)
            }
            throw WorldError.invalid("Unterminated SNBT string")
        }
    }
}

extension NBT {
    package func preservingEmptyListTypes(from original: NBT) -> NBT {
        switch (self,original) {
        case (.list(_,let values),.list(let tag,let old)):
            if values.isEmpty { return .list(type: tag,[]) }
            return .list(type: values[0].tag,values.enumerated().map { i,value in i < old.count ? value.preservingEmptyListTypes(from: old[i]) : value })
        case (.compound(let fields),.compound(let old)):
            return .compound(Dictionary(uniqueKeysWithValues: fields.map { key,value in
                guard let previous = old[key] else { return (key,value) }
                let preserved = ["Items","Inventory","EnderItems"].contains(key)
                    ? value.preservingInventoryListTypes(from: previous) : value.preservingEmptyListTypes(from: previous)
                return (key,preserved)
            }))
        default: return self
        }
    }

    private func preservingInventoryListTypes(from original: NBT) -> NBT {
        guard case .list(10,let values) = self,case .list(10,let old) = original else {
            return preservingEmptyListTypes(from: original)
        }
        let slots = values.compactMap { $0["Slot"]?.integer },oldSlots = old.compactMap { $0["Slot"]?.integer }
        guard slots.count == values.count,oldSlots.count == old.count,
              Set(slots).count == slots.count,Set(oldSlots).count == oldSlots.count else {
            return preservingEmptyListTypes(from: original)
        }
        let previous = Dictionary(uniqueKeysWithValues: zip(oldSlots,old))
        return .list(type: 10,zip(slots,values).map { slot,value in
            previous[slot].map { value.preservingEmptyListTypes(from: $0) } ?? value
        })
    }
}
