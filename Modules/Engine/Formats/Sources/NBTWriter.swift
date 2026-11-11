import Foundation
import WorldModel
import zlib

package struct NBTWriter {
    private static let byteLimit = 64 << 20
    private var bytes = Data()
    private var nodes = 0
    private var littleEndian = false

    package static func encode(_ root: NBT, littleEndian: Bool = false) throws -> Data {
        guard case .compound = root else { throw WorldError.invalid("NBT root must be a compound") }
        var writer = Self()
        writer.littleEndian = littleEndian
        writer.bytes.append(10)
        try writer.string("")
        try writer.payload(root, depth: 0)
        return writer.bytes
    }
    private mutating func integer<T: FixedWidthInteger>(_ n: T) {
        var n = littleEndian ? n.littleEndian : n.bigEndian
        withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) }
    }
    private mutating func string(_ text: String) throws {
        if littleEndian {
            let data = Data(text.utf8)
            guard data.count <= 65535 else { throw WorldError.invalid("NBT string exceeds 65535 bytes") }
            integer(UInt16(data.count))
            bytes.append(data)
            return
        }
        var encoded = Data()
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
        guard encoded.count <= 65535 else { throw WorldError.invalid("NBT string exceeds 65535 bytes") }
        integer(UInt16(encoded.count))
        bytes.append(encoded)
    }
    private mutating func count(_ n: Int, maximum: Int = 8_388_608) throws {
        guard n >= 0, n <= maximum else { throw WorldError.invalid("NBT array exceeds its limit") }
        integer(Int32(n))
    }
    private mutating func payload(_ value: NBT, depth: Int) throws {
        var current: (NBT, Int)? = (value, depth)
        var stack: [NBTChildCursor] = []
        while current != nil || !stack.isEmpty {
            if let (value, depth) = current {
                nodes += 1
                guard depth < NBTLimits.maximumDepth, nodes <= 8_388_608, bytes.count <= Self.byteLimit else {
                    throw WorldError.invalid("NBT exceeds its depth or size limit")
                }
                switch value {
                case .list(let type, let values):
                    guard values.allSatisfy({ $0.tag == type }), type <= 12, type != 0 || values.isEmpty else { throw WorldError.invalid("Invalid NBT list") }
                    bytes.append(type)
                    try count(values.count)
                    if !values.isEmpty { stack.append(NBTChildCursor(value, depth: depth)) }
                case .compound(let fields):
                    if fields.isEmpty { bytes.append(0) } else { stack.append(NBTChildCursor(value, depth: depth)) }
                default: try scalar(value)
                }
                current = nil
            }
            guard bytes.count <= Self.byteLimit else { throw WorldError.invalid("NBT exceeds its size limit") }
            if !stack.isEmpty {
                let index = stack.count - 1
                let depth = stack[index].depth
                if let (name, value) = stack[index].next() {
                    if let name {
                        bytes.append(value.tag)
                        try string(name)
                    }
                    current = (value, depth + 1)
                } else {
                    let frame = stack.removeLast()
                    if case .compound = frame.value { bytes.append(0) }
                }
            }
        }
        guard bytes.count <= Self.byteLimit else { throw WorldError.invalid("NBT exceeds its size limit") }
    }

    private mutating func scalar(_ value: NBT) throws {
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
        guard bytes.count <= 64 << 20 else { throw WorldError.invalid("NBT exceeds its size limit") }
    }
}

package enum Deflater {
    package static func encode(_ input: Data, gzip: Bool = false) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, 1, Z_DEFLATED, gzip ? 31 : 15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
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
