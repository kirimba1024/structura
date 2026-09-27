import Foundation

indirect enum NBT: Sendable {
    case byte(Int8), short(Int16), int(Int32), long(Int64), float(Float), double(Double)
    case bytes(Data), string(String), list(type: UInt8, [NBT]), compound([String: NBT]), ints([Int32]), longs([UInt64])

    subscript(_ name: String) -> NBT? {
        guard case .compound(let fields) = self else { return nil }
        return fields[name]
    }
    func compounds(_ name: String) throws -> [NBT] {
        guard case .list(let type, let values) = self,
              type == 10 || (type == 0 && values.isEmpty) else { throw WorldError.invalid("Invalid compound list: \(name)") }
        return values
    }
    var text: String? { if case .string(let value) = self { return value }; return nil }
    var items: [NBT] { if case .list(_, let value) = self { return value }; return [] }
    var fields: [String: NBT] { if case .compound(let value) = self { return value }; return [:] }
    var words: [UInt64]? { if case .longs(let value) = self { return value }; return nil }
    var number: Double? {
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

struct NBTReader {
    private var input: BinaryInput
    private var nodes = 0

    init(_ data: Data) { input = BinaryInput(data) }

    mutating func read() throws -> NBT {
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        let root = try payload(10, depth: 0)
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        return root
    }

    private mutating func payload(_ kind: UInt8, depth: Int) throws -> NBT {
        nodes += 1
        guard depth < 64, nodes <= 1_000_000 else { throw WorldError.invalid("NBT nesting or node limit exceeded") }
        switch kind {
        case 1: return .byte(Int8(bitPattern: try input.u8()))
        case 2: return .short(Int16(bitPattern: try input.u16()))
        case 3: return .int(Int32(bitPattern: try input.u32()))
        case 4: return .long(Int64(bitPattern: try input.u64()))
        case 5: return .float(Float(bitPattern: try input.u32()))
        case 6: return .double(Double(bitPattern: try input.u64()))
        case 7: return .bytes(Data(try input.take(input.count())))
        case 8: return .string(try input.string())
        case 9:
            let element = try input.u8(), count = try input.count()
            guard element <= 12, element != 0 || count == 0, count <= 1_000_000-nodes else { throw WorldError.invalid("Invalid NBT list type") }
            var items: [NBT] = []; items.reserveCapacity(count)
            for _ in 0..<count { items.append(try payload(element, depth: depth + 1)) }
            return .list(type: element, items)
        case 10:
            var fields: [String: NBT] = [:]
            while true {
                let type = try input.u8()
                if type == 0 { return .compound(fields) }
                let name = try input.string()
                guard fields[name] == nil else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
                fields[name] = try payload(type, depth: depth + 1)
            }
        case 11:
            let count = try input.count(stride: 4)
            var values: [Int32] = []; values.reserveCapacity(count)
            for _ in 0..<count { values.append(Int32(bitPattern: try input.u32())) }
            return .ints(values)
        case 12:
            let count = try input.count(stride: 8)
            var values: [UInt64] = []; values.reserveCapacity(count)
            for _ in 0..<count { values.append(try input.u64()) }
            return .longs(values)
        default: throw WorldError.invalid("Unsupported NBT tag: \(kind)")
        }
    }
}
