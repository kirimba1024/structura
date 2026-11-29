import Foundation
import WorldModel
import zlib

package struct NBTWriter {
    private static let byteLimit = 64 << 20
    private static let nodeLimit = 8_388_608
    private var bytes = Data()
    private var nodes = 0
    private var littleEndian = false
    private var validating = false
    private var validationBytes = 0
    private var stack: [NBTChildCursor] = []
    private var byteCount: Int { validating ? validationBytes : bytes.count }

    package static func encode(_ root: NBT, littleEndian: Bool = false) throws -> Data {
        try prepared(root, littleEndian: littleEndian, validating: false).bytes
    }

    package static func validate(_ root: NBT, littleEndian: Bool = false) throws {
        _ = try prepared(root, littleEndian: littleEndian, validating: true)
    }

    private static func prepared(_ root: NBT, littleEndian: Bool, validating: Bool) throws -> Self {
        guard case .compound = root else { throw WorldError.invalidNBTRoot }
        var writer = Self()
        writer.littleEndian = littleEndian
        writer.validating = validating
        writer.appendTag(10)
        try writer.string("")
        try writer.payload(root, depth: 0)
        return writer
    }

    package static func encode(_ root: NBT, blocks: StructureBlocks) throws -> Data {
        guard case .compound(var fields) = root else { throw WorldError.invalidNBTRoot }
        fields["blocks"] = .list(type: blocks.count == 0 ? blocks.emptyListType : 10, [])
        var writer = Self()
        writer.appendTag(10)
        try writer.string("")
        writer.nodes = 1
        var cursor = NBTChildCursor(.compound(fields), depth: 0)
        while let (name, value) = cursor.next() {
            guard let name else { throw WorldError.invalid("Invalid structure root field") }
            writer.appendTag(value.tag)
            try writer.string(name)
            if name == "blocks" {
                try writer.structureBlocks(blocks)
            } else {
                try writer.payload(value, depth: 1)
            }
        }
        writer.appendTag(0)
        guard writer.bytes.count <= Self.byteLimit else { throw WorldError.invalid("NBT exceeds its size limit") }
        return writer.bytes
    }

    private mutating func structureBlocks(_ blocks: StructureBlocks) throws {
        nodes += 1
        guard nodes <= Self.nodeLimit else { throw WorldError.invalid("NBT exceeds its depth or size limit") }
        let type: UInt8 = blocks.count == 0 ? blocks.emptyListType : 10
        guard type <= 12 else { throw WorldError.invalid("Invalid NBT list") }
        appendTag(type)
        try count(blocks.count)
        guard blocks.positions.count >= blocks.count * 3 else { throw WorldError.invalid("Invalid compact structure block positions") }
        for index in 0..<blocks.count {
            try payload(blocks.record(index), depth: 2)
        }
    }
    private mutating func integer<T: FixedWidthInteger>(_ n: T) {
        var n = littleEndian ? n.littleEndian : n.bigEndian
        withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) }
    }
    private mutating func appendTag(_ tag: UInt8) {
        if validating { validationBytes += 1 } else { bytes.append(tag) }
    }
    private mutating func string(_ text: String) throws {
        guard text.utf8.count <= 65535 else { throw WorldError.invalid("NBT string exceeds 65535 bytes") }
        var encoded = Data()
        if littleEndian {
            encoded = Data(text.utf8)
        } else {
            for unit in text.utf16 {
                if unit > 0 && unit < 128 {
                    encoded.append(UInt8(unit))
                } else if unit < 2048 {
                    encoded.append(UInt8(0xc0 | unit >> 6))
                    encoded.append(UInt8(0x80 | unit & 63))
                } else {
                    encoded.append(UInt8(0xe0 | unit >> 12))
                    encoded.append(UInt8(0x80 | unit >> 6 & 63))
                    encoded.append(UInt8(0x80 | unit & 63))
                }
            }
        }
        guard encoded.count <= 65535 else { throw WorldError.invalid("NBT string exceeds 65535 bytes") }
        if validating {
            validationBytes += 2 + encoded.count
        } else {
            integer(UInt16(encoded.count))
            bytes.append(encoded)
        }
    }
    private mutating func count(_ n: Int, maximum: Int = 8_388_608) throws {
        guard n >= 0, n <= maximum else { throw WorldError.invalid("NBT array exceeds its limit") }
        if validating { validationBytes += 4 } else { integer(Int32(n)) }
    }
    private mutating func payload(_ value: NBT, depth: Int) throws {
        var current: (NBT, Int)? = (value, depth)
        while current != nil || !stack.isEmpty {
            if let (value, depth) = current {
                nodes += 1
                guard depth < NBTLimits.maximumDepth, nodes <= Self.nodeLimit, byteCount <= Self.byteLimit else {
                    throw WorldError.invalid("NBT exceeds its depth or size limit")
                }
                switch value {
                case .list(let type, let values):
                    guard values.allSatisfy({ $0.tag == type }), type <= 12, type != 0 || values.isEmpty else { throw WorldError.invalid("Invalid NBT list") }
                    appendTag(type)
                    try count(values.count)
                    if !values.isEmpty { stack.append(NBTChildCursor(value, depth: depth)) }
                case .compound(let fields):
                    if fields.isEmpty { appendTag(0) } else { stack.append(NBTChildCursor(value, depth: depth)) }
                default: try scalar(value)
                }
                current = nil
            }
            guard byteCount <= Self.byteLimit else { throw WorldError.invalid("NBT exceeds its size limit") }
            if !stack.isEmpty {
                let index = stack.count - 1
                let depth = stack[index].depth
                if let (name, value) = stack[index].next() {
                    if let name {
                        appendTag(value.tag)
                        try string(name)
                    }
                    current = (value, depth + 1)
                } else {
                    let frame = stack.removeLast()
                    if case .compound = frame.value { appendTag(0) }
                }
            }
        }
        guard byteCount <= Self.byteLimit else { throw WorldError.invalid("NBT exceeds its size limit") }
    }

    private mutating func scalar(_ value: NBT) throws {
        if validating {
            try validateScalar(value)
        } else {
            switch value {
            case .byte(let n): integer(n)
            case .short(let n): integer(n)
            case .int(let n): integer(n)
            case .long(let n): integer(n)
            case .float(let n): integer(n.bitPattern)
            case .double(let n): integer(n.bitPattern)
            case .bytes(let data):
                try count(data.count, maximum: Self.byteLimit)
                bytes.append(data)
            case .string(let text): try string(text)
            case .ints(let values):
                try count(values.count)
                for n in values { integer(n) }
            case .longs(let values):
                try count(values.count)
                for n in values { integer(n) }
            case .list, .compound: throw WorldError.invalid("Invalid scalar NBT value")
            }
        }
        guard byteCount <= Self.byteLimit else { throw WorldError.invalid("NBT exceeds its size limit") }
    }

    private mutating func validateScalar(_ value: NBT) throws {
        switch value {
        case .byte(let n): validationBytes += MemoryLayout.size(ofValue: n)
        case .short(let n): validationBytes += MemoryLayout.size(ofValue: n)
        case .int(let n): validationBytes += MemoryLayout.size(ofValue: n)
        case .long(let n): validationBytes += MemoryLayout.size(ofValue: n)
        case .float(let n): validationBytes += MemoryLayout.size(ofValue: n)
        case .double(let n): validationBytes += MemoryLayout.size(ofValue: n)
        case .bytes(let data):
            try count(data.count, maximum: Self.byteLimit)
            validationBytes += data.count
        case .string(let text): try string(text)
        case .ints(let values):
            try count(values.count)
            validationBytes += values.count * MemoryLayout<Int32>.size
        case .longs(let values):
            try count(values.count)
            validationBytes += values.count * MemoryLayout<UInt64>.size
        case .list, .compound: throw WorldError.invalid("Invalid scalar NBT value")
        }
    }
}

package enum Deflater {
    package static func encode(_ input: Data, gzip: Bool = false, level: Int32 = 1) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, level, Z_DEFLATED, gzip ? 31 : 15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw WorldError.invalid("Unable to initialize compression")
        }
        defer { deflateEnd(&stream) }
        return try input.withUnsafeBytes { source in
            stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            var status = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBytes { destination in
                    stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(destination.count)
                    return deflate(&stream, Z_FINISH)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw WorldError.invalid("Compression failed") }
                output.append(contentsOf: buffer.prefix(buffer.count - Int(stream.avail_out)))
            } while status != Z_STREAM_END
            return output
        }
    }
}
