import Formats
import Foundation
import WorldModel

package enum JigsawFinalState {
    package static func parse(_ text: String) throws -> BlockState {
        guard text.utf8.count <= 1 << 20 else { throw WorldError.invalid("Jigsaw final state exceeds 1 MiB") }
        var reader = Reader(text: Array(text.unicodeScalars))
        let name = try BlockState(identifier: reader.identifier()).name
        let properties = try reader.properties()
        if reader.peek == "{" { _ = try SNBT.decode(reader.compound()) }
        let state = BlockState(name: name, properties: properties)
        return name.hasPrefix("minecraft:") ? try BlockCatalog.resolve(state.identifier) : state
    }

    private struct Reader {
        let text: [UnicodeScalar]
        var index = 0
        var peek: UnicodeScalar? { index < text.count ? text[index] : nil }

        mutating func identifier() -> String {
            let start = index
            while let value = peek, (97...122).contains(value.value) || (48...57).contains(value.value) || "_:/.-".unicodeScalars.contains(value) { index += 1 }
            return String(String.UnicodeScalarView(text[start..<index]))
        }

        mutating func properties() throws -> [String: String] {
            guard peek == "[" else { return [:] }
            index += 1
            spaces()
            var result: [String: String] = [:]
            while peek != "]" {
                let key = try token()
                spaces()
                guard !key.isEmpty, result[key] == nil, peek == "=" else { throw invalid() }
                index += 1
                spaces()
                let value = try token()
                spaces()
                guard !value.isEmpty else { throw invalid() }
                result[key] = value
                if peek == "," {
                    index += 1
                    spaces()
                } else if peek != "]" {
                    throw invalid()
                }
            }
            index += 1
            return result
        }

        mutating func token() throws -> String {
            guard let first = peek else { throw invalid() }
            if first == "\"" || first == "'" {
                index += 1
                var result = ""
                while let value = peek {
                    index += 1
                    if value == first { return result }
                    if value == "\\" {
                        guard let escaped = peek, escaped == first || escaped == "\\" else { throw invalid() }
                        result.unicodeScalars.append(escaped)
                        index += 1
                    } else {
                        result.unicodeScalars.append(value)
                    }
                }
                throw invalid()
            }
            let start = index
            while let value = peek,
                (97...122).contains(value.value) || (65...90).contains(value.value) || (48...57).contains(value.value) || "_.+-".unicodeScalars.contains(value)
            { index += 1 }
            return String(String.UnicodeScalarView(text[start..<index]))
        }

        mutating func spaces() {
            while let value = peek,
                (9...13).contains(value.value) || (28...32).contains(value.value) || value.value == 0x1680 || (0x2000...0x2006).contains(value.value)
                    || (0x2008...0x200a).contains(value.value) || [0x2028, 0x2029, 0x205f, 0x3000].contains(value.value)
            { index += 1 }
        }

        mutating func compound() throws -> String {
            let start = index
            var closing: [UnicodeScalar] = []
            var quote: UnicodeScalar?
            while let value = peek {
                index += 1
                if let current = quote {
                    if value == "\\" {
                        guard peek != nil else { throw invalid() }
                        index += 1
                    } else if value == current {
                        quote = nil
                    }
                    continue
                }
                if value == "\"" || value == "'" {
                    quote = value
                } else if value == "{" || value == "[" {
                    guard closing.count < 512 else { throw invalid() }
                    closing.append(value == "{" ? "}" : "]")
                } else if value == "}" || value == "]" {
                    guard closing.popLast() == value else { throw invalid() }
                    if closing.isEmpty { return String(String.UnicodeScalarView(text[start..<index])) }
                }
            }
            throw invalid()
        }

        func invalid() -> WorldError { .invalid("Invalid jigsaw final state at character \(index + 1)") }
    }
}
