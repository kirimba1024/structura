import Foundation
import WorldModel
import zlib

package struct BinaryInput {
    package let bytes: [UInt8]
    package var offset = 0
    package let littleEndian: Bool
    package var remaining: Int { bytes.count - offset }

    package init(_ data: Data, littleEndian: Bool = false) {
        bytes = Array(data)
        self.littleEndian = littleEndian
    }

    package mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= remaining else { throw WorldError.invalid("Truncated binary data at byte \(offset)") }
        defer { offset += count }
        return bytes[offset..<(offset + count)]
    }

    package mutating func u8() throws -> UInt8 { try take(1).first! }
    package mutating func u16() throws -> UInt16 {
        let n = try take(2).reduce(UInt16(0)) { ($0 << 8) | UInt16($1) }
        return littleEndian ? n.byteSwapped : n
    }
    package mutating func u32() throws -> UInt32 {
        let n = try take(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return littleEndian ? n.byteSwapped : n
    }
    package mutating func u64() throws -> UInt64 {
        let n = try take(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return littleEndian ? n.byteSwapped : n
    }
    package mutating func count(stride: Int = 1, maximum: Int = 8_388_608) throws -> Int {
        let n = Int(Int32(bitPattern: try u32()))
        guard n >= 0, n <= maximum, n <= remaining / stride else { throw WorldError.invalid("Invalid binary array length") }
        return n
    }

    package mutating func string() throws -> String {
        let raw = Array(try take(Int(u16())))
        if littleEndian {
            guard let text = String(bytes: raw, encoding: .utf8) else { throw WorldError.invalid("Invalid Bedrock UTF-8") }
            return text
        }
        var units: [UInt16] = []
        var i = 0
        while i < raw.count {
            let a = raw[i]
            i += 1
            if a < 0x80 {
                units.append(UInt16(a))
                continue
            }
            if a & 0xe0 == 0xc0, i < raw.count, raw[i] & 0xc0 == 0x80 {
                let value = UInt16(a & 31) << 6 | UInt16(raw[i] & 63)
                guard value >= 128 || (a == 0xc0 && raw[i] == 0x80) else { throw WorldError.invalid("Invalid NBT UTF-8") }
                units.append(value)
                i += 1
            } else if a & 0xf0 == 0xe0, i + 1 < raw.count, raw[i] & 0xc0 == 0x80, raw[i + 1] & 0xc0 == 0x80 {
                let value = UInt16(a & 15) << 12 | UInt16(raw[i] & 63) << 6 | UInt16(raw[i + 1] & 63)
                guard value >= 2048 else { throw WorldError.invalid("Invalid NBT UTF-8") }
                units.append(value)
                i += 2
            } else {
                guard let standard = String(bytes: raw, encoding: .utf8) else { throw WorldError.invalid("Invalid NBT string") }
                return standard
            }
        }
        var index = 0
        while index < units.count {
            let unit = units[index]
            if (0xd800...0xdbff).contains(unit) {
                guard index + 1 < units.count, (0xdc00...0xdfff).contains(units[index + 1]) else {
                    throw WorldError.invalid("NBT string contains an unpaired UTF-16 surrogate")
                }
                index += 2
            } else {
                guard !(0xdc00...0xdfff).contains(unit) else { throw WorldError.invalid("NBT string contains an unpaired UTF-16 surrogate") }
                index += 1
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}

package enum Inflater {
    package static func decode(_ input: Data, windowBits: Int32 = 47, limit: Int = 64 << 20) throws -> Data {
        guard input.count <= limit else { throw WorldError.invalid("Compressed input exceeds the read limit") }
        var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw WorldError.invalid("Unable to initialize decompression")
        }
        defer { inflateEnd(&stream) }
        return try input.withUnsafeBytes { source in
            stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBytes { destination in
                    stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(destination.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let count = buffer.count - Int(stream.avail_out)
                guard count <= limit - output.count else { throw WorldError.invalid("Decompressed data exceeds the read limit") }
                output.append(contentsOf: buffer.prefix(count))
                guard status == Z_OK || status == Z_STREAM_END else { throw WorldError.invalid("Corrupt or incomplete compressed data (\(status))") }
                if status == Z_OK && count == 0 { throw WorldError.invalid("Compressed stream made no progress") }
            } while status != Z_STREAM_END
            guard stream.avail_in == 0 else { throw WorldError.invalid("Trailing compressed data") }
            return output
        }
    }

    package static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))) }
    }
}
