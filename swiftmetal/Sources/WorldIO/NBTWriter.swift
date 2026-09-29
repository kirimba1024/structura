import Foundation
import zlib

struct NBTWriter {
    private var bytes = Data()
    private var nodes = 0
    private var littleEndian = false

    static func encode(_ root: NBT,littleEndian: Bool = false) throws -> Data {
        guard case .compound = root else { throw WorldError.invalid("NBT root must be a compound") }
        var writer = Self(); writer.littleEndian = littleEndian; writer.bytes.append(10); try writer.string(""); try writer.payload(root,depth: 0)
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
            integer(UInt16(data.count)); bytes.append(data); return
        }
        var encoded = Data()
        for unit in text.utf16 {
            if unit > 0 && unit < 128 { encoded.append(UInt8(unit)) }
            else if unit < 2048 { encoded.append(UInt8(0xc0 | unit >> 6)); encoded.append(UInt8(0x80 | unit & 63)) }
            else { encoded.append(UInt8(0xe0 | unit >> 12)); encoded.append(UInt8(0x80 | unit >> 6 & 63)); encoded.append(UInt8(0x80 | unit & 63)) }
        }
        guard encoded.count <= 65535 else { throw WorldError.invalid("NBT string exceeds 65535 bytes") }
        integer(UInt16(encoded.count)); bytes.append(encoded)
    }
    private mutating func count(_ n: Int) throws {
        guard (0...8_388_608).contains(n) else { throw WorldError.invalid("NBT array exceeds its limit") }
        integer(Int32(n))
    }
    private mutating func payload(_ value: NBT,depth: Int) throws {
        nodes += 1
        guard depth < 64,nodes <= 8_388_608,bytes.count <= 64 << 20 else { throw WorldError.invalid("NBT exceeds its depth or size limit") }
        switch value {
        case .byte(let n): integer(n)
        case .short(let n): integer(n)
        case .int(let n): integer(n)
        case .long(let n): integer(n)
        case .float(let n): integer(n.bitPattern)
        case .double(let n): integer(n.bitPattern)
        case .bytes(let data): try count(data.count); bytes.append(data)
        case .string(let text): try string(text)
        case .ints(let values): try count(values.count); for n in values { integer(n) }
        case .longs(let values): try count(values.count); for n in values { integer(n) }
        case .list(let type,let values):
            guard values.allSatisfy({ $0.tag == type }),type <= 12,type != 0 || values.isEmpty else { throw WorldError.invalid("Invalid NBT list") }
            bytes.append(type); try count(values.count)
            for item in values { try payload(item,depth: depth+1) }
        case .compound(let fields):
            for name in fields.keys.sorted() {
                let item = fields[name]!
                bytes.append(item.tag); try string(name); try payload(item,depth: depth+1)
            }
            bytes.append(0)
        }
        guard bytes.count <= 64 << 20 else { throw WorldError.invalid("NBT exceeds its size limit") }
    }
}

extension NBT {
    var tag: UInt8 {
        switch self {
        case .byte: 1
        case .short: 2
        case .int: 3
        case .long: 4
        case .float: 5
        case .double: 6
        case .bytes: 7
        case .string: 8
        case .list: 9
        case .compound: 10
        case .ints: 11
        case .longs: 12
        }
    }
}

enum Deflater {
    static func encode(_ input: Data,gzip: Bool = false) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream,1,Z_DEFLATED,gzip ? 31 : 15,8,Z_DEFAULT_STRATEGY,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw WorldError.invalid("Unable to initialize compression")
        }
        defer { deflateEnd(&stream) }
        return try input.withUnsafeBytes { source in
            stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data(), buffer = [UInt8](repeating: 0,count: 65536), status = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBytes { destination in
                    stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress; stream.avail_out = uInt(destination.count)
                    return deflate(&stream,Z_FINISH)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw WorldError.invalid("Compression failed") }
                output.append(contentsOf: buffer.prefix(buffer.count-Int(stream.avail_out)))
            } while status != Z_STREAM_END
            return output
        }
    }
}
