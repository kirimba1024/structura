import Foundation
import Minecraft
import WorldModel

package enum LegacySection {
    package static func decode(_ bytes: Data) throws -> [Int] {
        guard (7...16391).contains(bytes.count) else { throw WorldError.invalid("Invalid legacy section length") }
        var input = BinaryInput(bytes, littleEndian: true)
        guard Data(try input.take(4)) == Data("SCS1".utf8) else { throw WorldError.invalid("Invalid legacy section signature") }
        let kind = try input.u8()
        let count = Int(try input.u16())
        guard count <= 4096 else { throw WorldError.invalid("Invalid legacy section count") }
        var result = [Int](repeating: -1, count: 4096)
        func signed(_ n: UInt32) -> Int { Int(Int32(bitPattern: n)) }
        switch kind {
        case 0: break
        case 1: result = [Int](repeating: signed(try input.u32()), count: 4096)
        case 2:
            var slots: [Int] = []
            for _ in 0..<count {
                let slot = Int(try input.u16())
                guard slot > (slots.last ?? -1), slot < 4096 else { throw WorldError.invalid("Invalid legacy sparse section") }
                slots.append(slot)
            }
            for slot in slots { result[slot] = signed(try input.u32()) }
        case 3:
            let n = Int(try input.u16())
            guard (2...4096).contains(n) else { throw WorldError.invalid("Invalid legacy section palette") }
            var palette: [Int] = []
            for _ in 0..<n { palette.append(signed(try input.u32())) }
            for i in result.indices {
                let index = try n <= 256 ? Int(input.u8()) : Int(input.u16())
                guard palette.indices.contains(index) else { throw WorldError.invalid("Invalid legacy palette index") }
                result[i] = palette[index]
            }
        case 4: for i in result.indices { result[i] = signed(try input.u32()) }
        default: throw WorldError.invalid("Unknown legacy section encoding")
        }
        guard input.remaining == 0, result.allSatisfy({ $0 >= -1 }), result.filter({ $0 >= 0 }).count == count else {
            throw WorldError.invalid("Corrupt legacy section contents")
        }
        return result
    }

    package static func point(_ index: Int, address: [Int]) throws -> [Int] {
        guard (0..<4096).contains(index), address.count == 3, address.allSatisfy({ (-1_875_000...1_875_000).contains($0) }) else {
            throw WorldError.invalid("Invalid legacy section address")
        }
        return try translated(address.map { $0 * 16 }, by: [index / 256, index / 16 % 16, index % 16])
    }

    package static func translated(_ point: [Int], by offset: [Int]) throws -> [Int] {
        guard point.count == 3, offset.count == 3, (point + offset).allSatisfy({ WorldLimits.horizontal.contains($0) }) else {
            throw WorldError.invalid("Invalid legacy block coordinate")
        }
        let result = zip(point, offset).map(+)
        guard result.allSatisfy({ WorldLimits.horizontal.contains($0) }) else {
            throw WorldError.invalid("Legacy block coordinate exceeds the supported world range")
        }
        return result
    }
}
