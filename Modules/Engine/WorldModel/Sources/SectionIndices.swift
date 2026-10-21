import Foundation

package struct SectionIndices: RandomAccessCollection, Equatable, Codable, Sendable {
    package let count: Int
    @usableFromInline let bits: Int
    @usableFromInline let uniform: UInt16
    @usableFromInline let words: [UInt64]
    package var startIndex: Int { 0 }
    package var endIndex: Int { count }
    package var byteCount: Int { words.count*MemoryLayout<UInt64>.stride }
    package var uniformValue: UInt16? { bits == 0 ? uniform : nil }
    package var packedData: Data {
        var values = [UInt64(count),UInt64(bits),UInt64(uniform)]+words
        for i in values.indices { values[i] = values[i].littleEndian }
        return values.withUnsafeBytes { Data($0) }
    }

    package init(_ values: [UInt16]) {
        count = values.count
        let first = values.first ?? 0
        guard values.contains(where: { $0 != first }) else {
            bits = 0; uniform = first; words = []
            return
        }
        bits = UInt16.bitWidth-(values.max() ?? 0).leadingZeroBitCount
        uniform = 0
        var packed = [UInt64](repeating: 0,count: (count*bits+UInt64.bitWidth-1)/UInt64.bitWidth)
        for (index,value) in values.enumerated() {
            let bit = index*bits,word = bit/UInt64.bitWidth,shift = bit%UInt64.bitWidth
            packed[word] |= UInt64(value) << shift
            if shift+bits > UInt64.bitWidth { packed[word+1] |= UInt64(value) >> (UInt64.bitWidth-shift) }
        }
        words = packed
    }

    @inlinable package subscript(index: Int) -> UInt16 {
        precondition(index >= 0 && index < count)
        guard bits > 0 else { return uniform }
        let bit = index*bits,word = bit/UInt64.bitWidth,shift = bit%UInt64.bitWidth
        var value = words[word] >> shift
        if shift+bits > UInt64.bitWidth { value |= words[word+1] << (UInt64.bitWidth-shift) }
        return UInt16(value & ((1 << bits)-1))
    }

    package static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.bits == rhs.bits && lhs.uniform == rhs.uniform && lhs.words == rhs.words
    }

    package init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([UInt16].self))
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.unkeyedContainer()
        for value in self { try values.encode(value) }
    }
}
