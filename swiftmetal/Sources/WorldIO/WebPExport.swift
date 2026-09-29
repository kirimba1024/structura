import Foundation

enum WebPExport {
    static func encode(_ image: RasterImage) throws -> Data {
        guard (1...16384).contains(image.width),(1...16384).contains(image.height),image.width <= 16_777_216/image.height,
              image.pixels.count == image.width*image.height*4 else { throw WorldError.invalid("Invalid WebP image size") }
        var bits = BitStream()
        bits.write(UInt32(image.width-1),14); bits.write(UInt32(image.height-1),14)
        bits.write(1,1); bits.write(0,3)
        bits.write(0,1); bits.write(0,1); bits.write(0,1)
        for alphabet in [280,256,256,256] {
            bits.write(0,1); bits.write(8,4)
            for symbol in [17,18,0,1,2,3,4,5,16,6,7,8] { bits.write(symbol == 0 || symbol == 8 ? 1 : 0,3) }
            bits.write(0,1)
            for i in 0..<alphabet { bits.write(i < 256 ? 1 : 0,1) }
        }
        bits.write(1,1); bits.write(0,1); bits.write(0,1); bits.write(0,1)
        let reversed: [UInt32] = (0..<256).map { n in
            var value = n,result: UInt32 = 0
            for _ in 0..<8 { result = result << 1 | UInt32(value & 1); value >>= 1 }
            return result
        }
        for i in stride(from: 0,to: image.pixels.count,by: 4) {
            for channel in [1,0,2,3] { bits.write(reversed[Int(image.pixels[i+channel])],8) }
        }
        var payload = Data([0x2f]); payload += bits.finish()
        var result = Data("RIFF".utf8)
        NativeExport.append(UInt32(12+payload.count+(payload.count & 1)),to: &result)
        result += Data("WEBPVP8L".utf8); NativeExport.append(UInt32(payload.count),to: &result)
        result += payload
        if payload.count & 1 != 0 { result.append(0) }
        return result
    }

    private struct BitStream {
        var bytes = Data()
        var buffer: UInt64 = 0
        var count = 0
        mutating func write(_ value: UInt32,_ length: Int) {
            buffer |= UInt64(value) << count; count += length
            while count >= 8 { bytes.append(UInt8(buffer & 255)); buffer >>= 8; count -= 8 }
        }
        mutating func finish() -> Data { if count > 0 { bytes.append(UInt8(buffer & 255)) }; return bytes }
    }
}
