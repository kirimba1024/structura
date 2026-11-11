import Formats
import Foundation
import WorldModel

package enum BlockExpression {
    private static let inputByteLimit = 64 << 10

    package static func predicate(_ text: String) throws -> BlockPredicate {
        guard text.utf8.count <= inputByteLimit else { throw WorldError.invalid("Block condition exceeds 64 KiB") }
        return try predicate(text, depth: 0)
    }

    private static func predicate(_ text: String, depth: Int) throws -> BlockPredicate {
        guard depth < 64 else { throw WorldError.invalid("Block condition nesting exceeds 64 levels") }
        let alternatives = try split(text, separator: "|")
        if alternatives.count > 1 { return try .oneOf(alternatives.map { try predicate($0, depth: depth + 1) }) }
        let terms = try split(text, separator: "&")
        if terms.count > 1 { return try .all(terms.map { try predicate($0, depth: depth + 1) }) }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.hasPrefix("!") {
            let operand = String(token.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !operand.isEmpty else { throw WorldError.invalid("Missing condition after !") }
            return try .not(predicate(operand, depth: depth + 1))
        }
        switch token {
        case "", "*": return .any
        case "air": return .air
        case "solid": return .solid
        case "nbt": return .hasBlockEntity
        default: break
        }
        if token.hasPrefix("nbt.") {
            let parts = token.dropFirst(4).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let path = try NBTPath(String(parts[0]))
            return try .nbt(path, parts.count == 1 ? nil : SNBT.decode("{value:" + parts[1] + "}")["value"])
        }
        if token.hasPrefix("y=") {
            let range = token.dropFirst(2).components(separatedBy: "..")
            guard range.count == 2, let low = Int(range[0]), let high = Int(range[1]), low <= high else { throw WorldError.invalid("Use y=minimum..maximum") }
            return .height(low...high)
        }
        if token.hasPrefix("@") {
            let parts = token.dropFirst().split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { throw WorldError.invalid("Use @property=value") }
            return .property(String(parts[0]), String(parts[1]))
        }
        let state = try BlockState(identifier: token)
        return state.properties.isEmpty ? .name(state.name) : .state(state)
    }

    private static func split(_ text: String, separator: Character) throws -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var depth = 0
        for char in text {
            if let mark = quote {
                current.append(char)
                if escaped { escaped = false } else if char == "\\" { escaped = true } else if char == mark { quote = nil }
            } else if char == "\"" || char == "'" {
                quote = char
                current.append(char)
            } else if char == "[" || char == "{" {
                depth += 1
                current.append(char)
            } else if char == "]" || char == "}" {
                depth -= 1
                current.append(char)
            } else if char == separator && depth == 0 {
                result.append(current)
                current = ""
            } else {
                current.append(char)
            }
            guard depth >= 0 else { throw WorldError.invalid("Unbalanced condition brackets") }
        }
        guard quote == nil, depth == 0 else { throw WorldError.invalid("Unclosed condition quote or bracket") }
        result.append(current)
        if result.count > 1, result.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            throw WorldError.invalid("Missing condition beside \(separator)")
        }
        return result
    }

    package static func pattern(_ text: String, seed: UInt64, gradient: BlockAxis?, manual: Bool = false) throws -> BlockPattern? {
        guard text.utf8.count <= inputByteLimit else { throw WorldError.invalid("Block mixture exceeds 64 KiB") }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        let items = text.split(separator: ";", maxSplits: 64, omittingEmptySubsequences: false)
        guard (1...64).contains(items.count) else { throw WorldError.invalid("Choose 1…64 mixture entries") }
        let entries = try items.map { item -> BlockPattern.Entry in
            let parts = item.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let weight: UInt64
            if parts.count == 2 {
                guard let n = UInt64(parts[0]), (1...1_000_000).contains(n) else { throw WorldError.invalid("Mixture weights must be 1…1,000,000") }
                weight = n
            } else {
                weight = 1
            }
            guard let state = parts.last, !state.isEmpty else { throw WorldError.invalid("Empty mixture") }
            let choice = try manual ? SurfacePlacement.choice(state) : BlockPattern.Entry(state: BlockCatalog.resolve(state), weight: 1)
            return BlockPattern.Entry(state: choice.state, weight: weight, retainsWater: choice.retainsWater, fixedConnections: choice.fixedConnections)
        }
        return BlockPattern(entries: entries, seed: seed, gradient: gradient)
    }

}
