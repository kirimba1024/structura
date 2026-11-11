import Foundation
import WorldModel

package struct NBTReader {
    private var input: BinaryInput
    private var nodes = 0
    private var preserveUnnamed = false
    private var preservedUnnamed = false

    package init(_ data: Data, littleEndian: Bool = false) { input = BinaryInput(data, littleEndian: littleEndian) }

    package mutating func read() throws -> NBT {
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        let root = try payload(10, depth: 0)
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        return root
    }

    mutating func readListRanges(at path: [String], check: @Sendable () throws -> Void) throws -> (payload: Range<Int>, records: [Range<Int>], type: UInt8)? {
        guard !path.isEmpty, path.count < NBTLimits.maximumDepth else { throw WorldError.invalid("Invalid NBT record path") }
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        var result: (payload: Range<Int>, records: [Range<Int>], type: UInt8)?
        var stack = [RecordCompound(path: path[...], depth: 0)]
        nodes += 1
        while !stack.isEmpty {
            try check()
            let index = stack.count - 1
            let depth = stack[index].depth
            let path = stack[index].path
            let type = try input.u8()
            if type == 0 {
                stack.removeLast()
                continue
            }
            let name = try input.string()
            guard stack[index].names.insert(NBTString(name)).inserted else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
            guard name.utf8.elementsEqual(path.first!.utf8) else {
                _ = try payload(type, depth: depth + 1)
                continue
            }
            if path.count > 1 {
                guard type == 10 else { throw WorldError.invalid("NBT record path does not lead through a compound") }
                nodes += 1
                guard depth + 1 < NBTLimits.maximumDepth, nodes <= 8_388_608 else { throw WorldError.invalid("NBT nesting or node limit exceeded") }
                stack.append(RecordCompound(path: path.dropFirst(), depth: depth + 1))
            } else {
                guard type == 9 else { throw WorldError.invalid("NBT record field must be a list") }
                nodes += 1
                guard depth + 1 < NBTLimits.maximumDepth, nodes <= 8_388_608 else { throw WorldError.invalid("NBT nesting or node limit exceeded") }
                let start = input.offset
                let element = try input.u8()
                let count = try input.count()
                guard element <= 12, element != 0 || count == 0, count <= 8_388_608 - nodes else { throw WorldError.invalid("Invalid NBT list type") }
                var records: [Range<Int>] = []
                records.reserveCapacity(count)
                for _ in 0..<count {
                    try check()
                    let start = input.offset
                    _ = try payload(element, depth: depth + 2)
                    records.append(start..<input.offset)
                }
                result = (start..<input.offset, records, element)
            }
        }
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        return result
    }

    private struct RecordCompound {
        let path: ArraySlice<String>
        let depth: Int
        var names = Set<NBTString>()
    }

    package mutating func readStructure() throws -> (root: NBT, blocks: StructureBlocks?) {
        preserveUnnamed = true
        guard try input.u8() == 10 else { throw WorldError.invalid("NBT root must be a compound") }
        _ = try input.string()
        var fields = NBTCompound()
        var unnamed: [NBT] = []
        var blocks: StructureBlocks?
        while true {
            let type = try input.u8()
            if type == 0 { break }
            let name = try input.string()
            guard fields[name] == nil || name.isEmpty else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
            guard name != "blocks" || blocks == nil else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
            if name == "blocks" && type == 9 {
                blocks = try blockList()
            } else {
                let value = try payload(type, depth: 1)
                try insert(value, name: name, fields: &fields, unnamed: &unnamed)
            }
        }
        guard input.remaining == 0 else { throw WorldError.invalid("Trailing NBT bytes") }
        try finishUnnamed(fields: &fields, unnamed: unnamed)
        guard !preservedUnnamed || fields["Materials"]?.text == "Alpha" else {
            throw WorldError.invalid("Duplicate unnamed NBT fields are only supported in legacy Alpha schematics")
        }
        return (.compound(fields), blocks)
    }

    private mutating func insert(_ value: NBT, name: String, fields: inout NBTCompound, unnamed: inout [NBT]) throws {
        if name.isEmpty, preserveUnnamed, fields[name] != nil || !unnamed.isEmpty {
            if let first = fields.removeValue(forKey: name) { unnamed.append(first) }
            unnamed.append(value)
            preservedUnnamed = true
        } else {
            guard fields[name] == nil else { throw WorldError.invalid("Duplicate NBT field: \(name)") }
            fields[name] = value
        }
    }

    private func finishUnnamed(fields: inout NBTCompound, unnamed: [NBT]) throws {
        guard !unnamed.isEmpty else { return }
        guard fields[LegacyBlockContext.recoveryField] == nil else {
            throw WorldError.invalid("Legacy unnamed-field preservation conflicts with an existing field")
        }
        fields[LegacyBlockContext.recoveryField] = .list(type: 10, unnamed.map { .compound(["Value": $0]) })
    }

    private mutating func blockList() throws -> StructureBlocks {
        let element = try input.u8()
        let count = try input.count(stride: 10, maximum: BlockClipboard.cellLimit)
        guard element <= 12, element == 10 || count == 0 else { throw WorldError.invalid("Structure blocks must be compounds") }
        var blocks = StructureBlocks()
        blocks.positions.reserveCapacity(count * 3)
        blocks.states.reserveCapacity(count)
        for index in 0..<count {
            var position: SIMD3<Int32>?
            var state: Int32?
            var extra = NBTCompound()
            while true {
                let type = try input.u8()
                if type == 0 { break }
                let name = try input.string()
                guard extra[name] == nil, name != "pos" || position == nil, name != "state" || state == nil else {
                    throw WorldError.invalid("Duplicate NBT field: \(name)")
                }
                if name == "pos" && type == 9 {
                    guard try input.u8() == 3, try input.count(stride: 4) == 3 else { throw WorldError.invalid("Invalid structure block position") }
                    let x = Int32(bitPattern: try input.u32())
                    let y = Int32(bitPattern: try input.u32())
                    let z = Int32(bitPattern: try input.u32())
                    position = SIMD3(x, y, z)
                } else if name == "state" && type == 3 {
                    state = Int32(bitPattern: try input.u32())
                } else {
                    extra[name] = try payload(type, depth: 3)
                }
            }
            guard let position, let state else { throw WorldError.invalid("Invalid structure block") }
            blocks.positions.append(position.x)
            blocks.positions.append(position.y)
            blocks.positions.append(position.z)
            blocks.states.append(state)
            if !extra.isEmpty { blocks.extras[index] = extra }
        }
        return blocks
    }

    private final class Container {
        let kind: UInt8
        let depth: Int
        var element: UInt8 = 0
        var remaining = 0
        var name = ""
        var fields = NBTCompound()
        var unnamed: [NBT] = []
        var items: [NBT] = []
        init(kind: UInt8, depth: Int) {
            self.kind = kind
            self.depth = depth
        }
    }

    private mutating func payload(_ kind: UInt8, depth: Int) throws -> NBT {
        var kind = kind
        var depth = depth
        var value: NBT?
        var stack: [Container] = []
        while true {
            if value == nil {
                nodes += 1
                guard depth < NBTLimits.maximumDepth, nodes <= 8_388_608 else { throw WorldError.invalid("NBT nesting or node limit exceeded") }
                if kind == 9 {
                    let element = try input.u8()
                    let count = try input.count()
                    guard element <= 12, element != 0 || count == 0, count <= 8_388_608 - nodes else { throw WorldError.invalid("Invalid NBT list type") }
                    if count == 0 {
                        value = .list(type: element, [])
                    } else {
                        let frame = Container(kind: kind, depth: depth)
                        frame.element = element
                        frame.remaining = count
                        frame.items.reserveCapacity(count)
                        stack.append(frame)
                        kind = element
                        depth += 1
                        continue
                    }
                } else if kind == 10 {
                    let element = try input.u8()
                    if element == 0 {
                        value = .compound([:])
                    } else {
                        let frame = Container(kind: kind, depth: depth)
                        frame.name = try input.string()
                        stack.append(frame)
                        kind = element
                        depth += 1
                        continue
                    }
                } else {
                    value = try scalar(kind)
                }
            }
            guard let current = value else { throw WorldError.invalid("Invalid NBT value") }
            guard let frame = stack.last else { return current }
            if frame.kind == 9 {
                frame.items.append(current)
                frame.remaining -= 1
                if frame.remaining == 0 {
                    stack.removeLast()
                    value = .list(type: frame.element, frame.items)
                } else {
                    kind = frame.element
                    depth = frame.depth + 1
                    value = nil
                }
            } else {
                try insert(current, name: frame.name, fields: &frame.fields, unnamed: &frame.unnamed)
                let element = try input.u8()
                if element == 0 {
                    stack.removeLast()
                    try finishUnnamed(fields: &frame.fields, unnamed: frame.unnamed)
                    value = .compound(frame.fields)
                } else {
                    frame.name = try input.string()
                    guard frame.fields[frame.name] == nil || preserveUnnamed && frame.name.isEmpty else {
                        throw WorldError.invalid("Duplicate NBT field: \(frame.name)")
                    }
                    kind = element
                    depth = frame.depth + 1
                    value = nil
                }
            }
        }
    }

    private mutating func scalar(_ kind: UInt8) throws -> NBT {
        switch kind {
        case 1: return .byte(Int8(bitPattern: try input.u8()))
        case 2: return .short(Int16(bitPattern: try input.u16()))
        case 3: return .int(Int32(bitPattern: try input.u32()))
        case 4: return .long(Int64(bitPattern: try input.u64()))
        case 5: return .float(Float(bitPattern: try input.u32()))
        case 6: return .double(Double(bitPattern: try input.u64()))
        case 7: return .bytes(Data(try input.take(input.count(maximum: min(input.remaining, StructureFormat.decodedLimit)))))
        case 8: return .string(try input.string())
        case 11:
            let count = try input.count(stride: 4)
            var values: [Int32] = []
            values.reserveCapacity(count)
            for _ in 0..<count { values.append(Int32(bitPattern: try input.u32())) }
            return .ints(values)
        case 12:
            let count = try input.count(stride: 8)
            var values: [UInt64] = []
            values.reserveCapacity(count)
            for _ in 0..<count { values.append(try input.u64()) }
            return .longs(values)
        default: throw WorldError.invalid("Unsupported NBT tag: \(kind)")
        }
    }
}
