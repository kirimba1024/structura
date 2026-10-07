import Foundation

struct SectionIndices: RandomAccessCollection, Equatable, Codable, Sendable {
    let count: Int
    private let bits: Int
    private let uniform: UInt16
    private let words: [UInt64]
    var startIndex: Int { 0 }
    var endIndex: Int { count }
    var byteCount: Int { words.count*MemoryLayout<UInt64>.stride }

    init(_ values: [UInt16]) {
        count = values.count
        let first = values.first ?? 0
        guard values.contains(where: { $0 != first }) else {
            bits = 0; uniform = first; words = []
            return
        }
        bits = UInt16.bitWidth-(values.max() ?? 0).leadingZeroBitCount
        uniform = 0
        var packed = [UInt64](repeating: 0,count: (count*bits+63)/64)
        for (index,value) in values.enumerated() {
            let bit = index*bits,word = bit/64,shift = bit%64
            packed[word] |= UInt64(value) << shift
            if shift+bits > 64 { packed[word+1] |= UInt64(value) >> (64-shift) }
        }
        words = packed
    }

    subscript(index: Int) -> UInt16 {
        precondition(index >= 0 && index < count)
        guard bits > 0 else { return uniform }
        let bit = index*bits,word = bit/64,shift = bit%64
        var value = words[word] >> shift
        if shift+bits > 64 { value |= words[word+1] << (64-shift) }
        return UInt16(value & ((1 << bits)-1))
    }

    static func == (lhs: Self,rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.bits == rhs.bits && lhs.uniform == rhs.uniform && lhs.words == rhs.words
    }

    init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode([UInt16].self))
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.unkeyedContainer()
        for value in self { try values.encode(value) }
    }
}
