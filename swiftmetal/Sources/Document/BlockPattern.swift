import Foundation

indirect enum BlockPredicate: Sendable {
    case any, air, solid
    case state(BlockState)
    case name(String)
    case property(String,String)
    case height(ClosedRange<Int>)
    case hasBlockEntity
    case nbt(NBTPath,NBT?)
    case all([BlockPredicate]), oneOf([BlockPredicate]), not(BlockPredicate)

    func matches(_ state: BlockState,at p: BlockPosition,object: BlockEntity?) -> Bool {
        switch self {
        case .any: true
        case .air: state.isAir
        case .solid: !state.isAir && !state.isOmitted
        case .state(let expected): state.name == expected.name && expected.properties.allSatisfy { state.properties[$0.key] == $0.value }
        case .name(let name): state.name == name
        case .property(let key,let value): state.properties[key] == value
        case .height(let range): range.contains(p.y)
        case .hasBlockEntity: object != nil
        case .nbt(let path,let expected): object.flatMap { path.value(in: $0.data) }.map { expected == nil || $0 == expected } ?? false
        case .all(let items): items.allSatisfy { $0.matches(state,at: p,object: object) }
        case .oneOf(let items): items.contains { $0.matches(state,at: p,object: object) }
        case .not(let item): !item.matches(state,at: p,object: object)
        }
    }

    static func parse(_ text: String) throws -> Self {
        let alternatives = try split(text,separator: "|")
        if alternatives.count > 1 { return try .oneOf(alternatives.map(parse)) }
        let terms = try split(text,separator: "&")
        if terms.count > 1 { return try .all(terms.map(parse)) }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.hasPrefix("!") { return try .not(parse(String(token.dropFirst()))) }
        switch token {
        case "", "*": return .any
        case "air": return .air
        case "solid": return .solid
        case "nbt": return .hasBlockEntity
        default: break
        }
        if token.hasPrefix("nbt.") {
            let parts = token.dropFirst(4).split(separator: "=",maxSplits: 1,omittingEmptySubsequences: false)
            let path = try NBTPath(String(parts[0]))
            return try .nbt(path,parts.count == 1 ? nil : SNBT.decode("{value:"+parts[1]+"}")["value"])
        }
        if token.hasPrefix("y=") {
            let range = token.dropFirst(2).components(separatedBy: "..")
            guard range.count == 2,let low = Int(range[0]),let high = Int(range[1]),low <= high else { throw WorldError.invalid("Use y=minimum..maximum") }
            return .height(low...high)
        }
        if token.hasPrefix("@") {
            let parts = token.dropFirst().split(separator: "=",maxSplits: 1)
            guard parts.count == 2 else { throw WorldError.invalid("Use @property=value") }
            return .property(String(parts[0]),String(parts[1]))
        }
        let state = try BlockState(identifier: token)
        return state.properties.isEmpty ? .name(state.name) : .state(state)
    }

    private static func split(_ text: String,separator: Character) throws -> [String] {
        var result: [String] = [],current = "",quote: Character?,escaped = false,depth = 0
        for char in text {
            if let mark = quote {
                current.append(char)
                if escaped { escaped = false }
                else if char == "\\" { escaped = true }
                else if char == mark { quote = nil }
            } else if char == "\"" || char == "'" { quote = char; current.append(char) }
            else if char == "[" || char == "{" { depth += 1; current.append(char) }
            else if char == "]" || char == "}" { depth -= 1; current.append(char) }
            else if char == separator && depth == 0 { result.append(current); current = "" }
            else { current.append(char) }
            guard depth >= 0 else { throw WorldError.invalid("Unbalanced condition brackets") }
        }
        guard quote == nil,depth == 0 else { throw WorldError.invalid("Unclosed condition quote or bracket") }
        result.append(current)
        if result.count > 1,result.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { throw WorldError.invalid("Missing condition beside \(separator)") }
        return result
    }
}

struct BlockPattern: Sendable {
    struct Entry: Sendable { let state: BlockState; let weight: UInt64 }
    let entries: [Entry]
    let seed: UInt64
    var gradient: BlockAxis? = nil

    static func parse(_ text: String,seed: UInt64,gradient: BlockAxis?) throws -> Self? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        let entries = try text.split(separator: ";").map { item -> Entry in
            let parts = item.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "*",maxSplits: 1)
            let weight: UInt64
            if parts.count == 2 {
                guard let n = UInt64(parts[0]),(1...1_000_000).contains(n) else { throw WorldError.invalid("Mixture weights must be 1…1,000,000") }
                weight = n
            } else { weight = 1 }
            guard let state = parts.last else { throw WorldError.invalid("Empty mixture") }
            return try Entry(state: BlockCatalog.resolve(String(state)),weight: weight)
        }
        guard !entries.isEmpty,entries.count <= 64 else { throw WorldError.invalid("Choose 1…64 mixture entries") }
        return Self(entries: entries,seed: seed,gradient: gradient)
    }

    func state(at p: BlockPosition,in selection: BlockSelection) -> BlockState {
        let total = entries.reduce(UInt64(0)) { $0+$1.weight }
        var value: UInt64
        if let axis = gradient {
            let offset = SIMD3(p.x-selection.lower.x,p.y-selection.lower.y,p.z-selection.lower.z)[axis.index]
            value = min(total-1,UInt64(offset)*total/UInt64(selection.dimensions[axis.index]))
        } else {
            var hash = seed ^ (UInt64(bitPattern: Int64(p.x)) &* 0x9e3779b185ebca87)
            hash ^= UInt64(bitPattern: Int64(p.y)) &* 0xc2b2ae3d27d4eb4f
            hash ^= UInt64(bitPattern: Int64(p.z)) &* 0x165667b19e3779f9
            hash = (hash ^ (hash >> 30)) &* 0xbf58476d1ce4e5b9
            hash = (hash ^ (hash >> 27)) &* 0x94d049bb133111eb
            value = (hash ^ (hash >> 31)) % total
        }
        for entry in entries { if value < entry.weight { return entry.state }; value -= entry.weight }
        return entries.last!.state
    }
}
