import Foundation

indirect enum NBT: Codable, Equatable, Sendable {
    case byte(Int8), short(Int16), int(Int32), long(Int64), float(Float), double(Double)
    case bytes(Data), string(String), list(type: UInt8, [NBT]), compound([String: NBT]), ints([Int32]), longs([UInt64])

    static func == (lhs: NBT,rhs: NBT) -> Bool {
        switch (lhs,rhs) {
        case (.byte(let a),.byte(let b)): a == b
        case (.short(let a),.short(let b)): a == b
        case (.int(let a),.int(let b)): a == b
        case (.long(let a),.long(let b)): a == b
        case (.float(let a),.float(let b)): a.bitPattern == b.bitPattern
        case (.double(let a),.double(let b)): a.bitPattern == b.bitPattern
        case (.bytes(let a),.bytes(let b)): a == b
        case (.string(let a),.string(let b)): a == b
        case (.list(let at,let a),.list(let bt,let b)): at == bt && a == b
        case (.compound(let a),.compound(let b)): a == b
        case (.ints(let a),.ints(let b)): a == b
        case (.longs(let a),.longs(let b)): a == b
        default: false
        }
    }

    subscript(_ name: String) -> NBT? {
        guard case .compound(let fields) = self else { return nil }
        return fields[name]
    }
    func compounds(_ name: String) throws -> [NBT] {
        guard case .list(let type, let values) = self,
              type == 10 || values.isEmpty else { throw WorldError.invalid("Invalid compound list: \(name)") }
        return values
    }
    var text: String? { if case .string(let value) = self { return value }; return nil }
    var items: [NBT] { if case .list(_, let value) = self { return value }; return [] }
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

    init(_ data: Data,littleEndian: Bool = false) { input = BinaryInput(data,littleEndian: littleEndian) }

    mutating func read() throws -> NBT {
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        let root = try payload(10, depth: 0)
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        return root
    }

    mutating func readStructure() throws -> (root: NBT,blocks: StructureBlocks?) {
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        var fields: [String: NBT] = [:],blocks: StructureBlocks?
        while true {
            let type = try input.u8()
            if type == 0 { break }
            let name = try input.string()
            guard fields[name] == nil,name != "blocks" || blocks == nil else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
            if name == "blocks" && type == 9 { blocks = try blockList() } else { fields[name] = try payload(type,depth: 1) }
        }
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        return (.compound(fields),blocks)
    }

    private mutating func blockList() throws -> StructureBlocks {
        let element = try input.u8(),count = try input.count(stride: 10,maximum: BlockClipboard.cellLimit)
        guard element == 10 || count == 0 else { throw WorldError.invalid("Structure blocks must be compounds") }
        var blocks = StructureBlocks()
        blocks.positions.reserveCapacity(count*3); blocks.states.reserveCapacity(count)
        for index in 0..<count {
            var position: SIMD3<Int32>?,state: Int32?,extra: [String: NBT] = [:]
            while true {
                let type = try input.u8()
                if type == 0 { break }
                let name = try input.string()
                guard extra[name] == nil,name != "pos" || position == nil,name != "state" || state == nil else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
                if name == "pos" && type == 9 {
                    guard try input.u8() == 3,try input.count(stride: 4) == 3 else { throw WorldError.invalid("Invalid structure block position") }
                    let x = Int32(bitPattern: try input.u32()),y = Int32(bitPattern: try input.u32()),z = Int32(bitPattern: try input.u32())
                    position = SIMD3(x,y,z)
                } else if name == "state" && type == 3 {
                    state = Int32(bitPattern: try input.u32())
                } else {
                    extra[name] = try payload(type,depth: 3)
                }
            }
            guard let position,let state else { throw WorldError.invalid("Invalid structure block") }
            blocks.positions.append(position.x); blocks.positions.append(position.y); blocks.positions.append(position.z)
            blocks.states.append(state)
            if !extra.isEmpty { blocks.extras[index] = extra }
        }
        return blocks
    }

    private mutating func payload(_ kind: UInt8, depth: Int) throws -> NBT {
        nodes += 1
        guard depth < 64, nodes <= 8_388_608 else { throw WorldError.invalid("NBT nesting or node limit exceeded") }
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
            guard element <= 12, element != 0 || count == 0, count <= 8_388_608-nodes else { throw WorldError.invalid("Invalid NBT list type") }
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
