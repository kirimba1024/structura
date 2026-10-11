import WorldModel
import Foundation

package struct NBTReader {
    private var input: BinaryInput
    private var nodes = 0

    package init(_ data: Data,littleEndian: Bool = false) { input = BinaryInput(data,littleEndian: littleEndian) }

    package mutating func read() throws -> NBT {
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        let root = try payload(10, depth: 0)
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        return root
    }

    package mutating func readStructure() throws -> (root: NBT,blocks: StructureBlocks?) {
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
