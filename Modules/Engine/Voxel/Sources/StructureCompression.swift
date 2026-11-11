import Foundation
import WorldModel
import zlib

package enum StructureCompression {
    package static func ratio(_ value: BlockClipboard, solid: [Bool], check: @Sendable () throws -> Void = {}) throws -> Double {
        try check()
        var stream = z_stream()
        guard deflateInit_(&stream, 9, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return 0 }
        defer { deflateEnd(&stream) }
        var input = Data()
        var output = [UInt8](repeating: 0, count: 65_536)
        var rawBytes = 0
        var compressedBytes = 0
        input.reserveCapacity(output.count)
        func flush(final: Bool) throws -> Bool {
            try check()
            rawBytes += input.count
            let success = try input.withUnsafeBytes { source in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(source.count)
                var status: Int32 = Z_OK
                repeat {
                    try check()
                    status = output.withUnsafeMutableBufferPointer { target in
                        stream.next_out = target.baseAddress
                        stream.avail_out = uInt(target.count)
                        return deflate(&stream, final ? Z_FINISH : Z_NO_FLUSH)
                    }
                    compressedBytes += output.count - Int(stream.avail_out)
                    guard status == Z_OK || status == Z_STREAM_END else { return false }
                } while stream.avail_in > 0 || stream.avail_out == 0 || final && status != Z_STREAM_END
                return true
            }
            input.removeAll(keepingCapacity: true)
            return success
        }
        let size = value.size
        let plane = size.x * size.z
        var visited = 0
        for x in 0..<size.x {
            for y in 0..<size.y {
                for z in 0..<size.z {
                    if visited & 4095 == 0 { try check() }
                    visited += 1
                    let i = x + z * size.x + y * plane
                    guard solid[i] else { continue }
                    for n in [UInt32(x), UInt32(y), UInt32(z), value.indices[i]] {
                        withUnsafeBytes(of: n.bigEndian) { input.append(contentsOf: $0) }
                    }
                    if input.count == output.count {
                        guard try flush(final: false) else { return 0 }
                    }
                }
            }
        }
        guard rawBytes + input.count > 0, try flush(final: true) else { return 0 }
        return Double(compressedBytes) / Double(rawBytes)
    }
}
