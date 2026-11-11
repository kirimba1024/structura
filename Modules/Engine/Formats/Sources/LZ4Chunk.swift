import Foundation
import WorldModel

package enum LZ4Chunk {
    package static func encode(_ data: Data, limit: Int = 64 << 20) throws -> Data {
        let blockSize = 1 << 16
        let headers = (data.count / blockSize + (data.count % blockSize == 0 ? 0 : 1) + 1) * 21
        guard data.count <= limit, headers <= limit - data.count else { throw WorldError.invalid("LZ4 output exceeds the read limit") }
        var output = Data()
        output.reserveCapacity(data.count + headers)
        func append(_ block: Data) {
            output.append(contentsOf: "LZ4Block".utf8)
            output.append(0x16)
            for value in [UInt32(block.count), UInt32(block.count), block.isEmpty ? 0 : hash(block, seed: 0x9747_b28c) & 0x0fff_ffff] {
                var word = value.littleEndian
                withUnsafeBytes(of: &word) { output.append(contentsOf: $0) }
            }
            output.append(block)
        }
        for start in stride(from: 0, to: data.count, by: blockSize) {
            let lower = data.startIndex + start
            let upper = data.startIndex + min(data.count, start + blockSize)
            append(Data(data[lower..<upper]))
        }
        append(Data())
        return output
    }

    package static func decode(_ data: Data, limit: Int = 64 << 20) throws -> Data {
        guard data.count <= limit else { throw WorldError.invalid("LZ4 input exceeds the read limit") }
        var input = BinaryInput(data)
        var output = Data()
        while input.remaining > 0 {
            guard Array(try input.take(8)) == Array("LZ4Block".utf8) else { throw WorldError.invalid("Invalid Java LZ4 stream header") }
            let token = try input.u8()
            let method = token & 0xf0
            let compressed = Int(try input.u32().byteSwapped)
            let size = Int(try input.u32().byteSwapped)
            let checksum = try input.u32().byteSwapped
            guard method == 0x10 || method == 0x20, size <= 1 << (10 + Int(token & 15)), size <= limit - output.count,
                compressed <= input.remaining, compressed > 0 || size == 0, method != 0x10 || size == compressed
            else {
                throw WorldError.invalid("Invalid LZ4 block size or method")
            }
            if size == 0 {
                guard compressed == 0, checksum == 0, input.remaining == 0 else { throw WorldError.invalid("Invalid LZ4 end marker") }
                return output
            }
            let bytes = Data(try input.take(compressed))
            let block = method == 0x10 ? bytes : try unpack(bytes, size: size)
            guard hash(block, seed: 0x9747_b28c) & 0x0fff_ffff == checksum else { throw WorldError.invalid("LZ4 block checksum mismatch") }
            output.append(block)
        }
        throw WorldError.invalid("Missing LZ4 end marker")
    }

    package static func unpack(_ data: Data, size: Int) throws -> Data {
        var input = BinaryInput(data)
        var output: [UInt8] = []
        output.reserveCapacity(size)
        func length(_ initial: Int, _ input: inout BinaryInput) throws -> Int {
            var count = initial
            if count == 15 {
                var next = 255
                while next == 255 {
                    next = Int(try input.u8())
                    count += next
                    guard count <= size else { throw WorldError.invalid("LZ4 sequence exceeds its block") }
                }
            }
            return count
        }
        while input.remaining > 0 {
            let token = try input.u8()
            let literals = try length(Int(token >> 4), &input)
            guard literals <= size - output.count else { throw WorldError.invalid("LZ4 literals exceed the output") }
            output.append(contentsOf: try input.take(literals))
            if input.remaining == 0 { break }
            let distance = Int(try input.u16().byteSwapped)
            let count = try length(Int(token & 15), &input) + 4
            guard distance > 0, distance <= output.count, count <= size - output.count else { throw WorldError.invalid("Invalid LZ4 match") }
            for _ in 0..<count { output.append(output[output.count - distance]) }
        }
        guard output.count == size else { throw WorldError.invalid("LZ4 decoded size mismatch") }
        return Data(output)
    }

    package static func hash(_ data: Data, seed: UInt32 = 0) -> UInt32 {
        let bytes = Array(data)
        let p1: UInt32 = 0x9e37_79b1
        let p2: UInt32 = 0x85eb_ca77
        let p3: UInt32 = 0xc2b2_ae3d
        let p4: UInt32 = 0x27d4_eb2f
        let p5: UInt32 = 0x1656_67b1
        func rotate(_ n: UInt32, _ bits: Int) -> UInt32 { (n << bits) | (n >> (32 - bits)) }
        func word(_ i: Int) -> UInt32 { UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24 }
        var offset = 0
        var result = seed &+ p5
        if bytes.count >= 16 {
            var lanes = [seed &+ p1 &+ p2, seed &+ p2, seed, seed &- p1]
            while offset <= bytes.count - 16 {
                for lane in 0..<4 { lanes[lane] = rotate(lanes[lane] &+ word(offset + lane * 4) &* p2, 13) &* p1 }
                offset += 16
            }
            result = rotate(lanes[0], 1) &+ rotate(lanes[1], 7) &+ rotate(lanes[2], 12) &+ rotate(lanes[3], 18)
        }
        result &+= UInt32(bytes.count)
        while offset + 4 <= bytes.count {
            result = rotate(result &+ word(offset) &* p3, 17) &* p4
            offset += 4
        }
        while offset < bytes.count {
            result = rotate(result &+ UInt32(bytes[offset]) &* p5, 11) &* p1
            offset += 1
        }
        result = (result ^ (result >> 15)) &* p2
        result = (result ^ (result >> 13)) &* p3
        return result ^ (result >> 16)
    }
}
